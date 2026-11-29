import Foundation

struct PhoneEndpoint: Equatable, Sendable {
    let host: String
    let port: Int
}

enum TransportEvent: Equatable, Sendable {
    case opened
    case textReceived(String)
    case closed(String?)
    case failed(String?)
}

protocol PhoneSessionTransport: AnyObject, Sendable {
    var events: AsyncStream<TransportEvent> { get }
    func connect(to endpoint: PhoneEndpoint)
    func send(_ text: String) -> Bool
    func disconnect()
    func close()
}

final class URLSessionWebSocketTransport: NSObject, PhoneSessionTransport, URLSessionWebSocketDelegate, @unchecked Sendable {
    let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let lock = NSLock()
    private var session: URLSession!
    private var socketTask: URLSessionWebSocketTask?
    private var pingTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var isOpen = false
    private let pingIntervalNanoseconds: UInt64

    init(pingIntervalSeconds: TimeInterval = 20) {
        self.pingIntervalNanoseconds = UInt64(max(1, pingIntervalSeconds) * 1_000_000_000)
        var capturedContinuation: AsyncStream<TransportEvent>.Continuation!
        self.events = AsyncStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            capturedContinuation = continuation
        }
        self.continuation = capturedContinuation
        super.init()

        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 0
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func connect(to endpoint: PhoneEndpoint) {
        let host = endpoint.host.contains(":") && !endpoint.host.hasPrefix("[")
            ? "[\(endpoint.host)]"
            : endpoint.host
        guard let url = URL(string: "ws://\(host):\(endpoint.port)/agentgrid") else {
            continuation.yield(.failed("无效的 WebSocket 地址"))
            return
        }

        let currentGeneration: UInt64
        let task: URLSessionWebSocketTask

        lock.lock()
        generation &+= 1
        currentGeneration = generation
        isOpen = false
        pingTask?.cancel()
        pingTask = nil
        socketTask?.cancel(with: .normalClosure, reason: nil)
        task = session.webSocketTask(with: url)
        task.maximumMessageSize = 4 * 1_024 * 1_024
        socketTask = task
        lock.unlock()

        task.resume()
        receiveNext(from: task, generation: currentGeneration)
    }

    func send(_ text: String) -> Bool {
        lock.lock()
        let task = socketTask
        let currentGeneration = generation
        let open = isOpen
        lock.unlock()

        guard let task, open else {
            return false
        }

        task.send(.string(text)) { [weak self] error in
            guard let self, let error else { return }
            self.handleFailure(for: task, generation: currentGeneration, reason: error.localizedDescription)
        }
        return true
    }

    func disconnect() {
        lock.lock()
        generation &+= 1
        isOpen = false
        pingTask?.cancel()
        pingTask = nil
        let task = socketTask
        socketTask = nil
        lock.unlock()

        task?.cancel(with: .normalClosure, reason: "用户断开".data(using: .utf8))
    }

    func close() {
        disconnect()
        session.invalidateAndCancel()
        continuation.finish()
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        let acceptedGeneration: UInt64? = lock.withLock {
            guard socketTask === webSocketTask else { return nil }
            isOpen = true
            return generation
        }
        guard let acceptedGeneration else { return }
        startPingLoop(for: webSocketTask, generation: acceptedGeneration)
        continuation.yield(.opened)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let shouldEmit: Bool = lock.withLock {
            guard socketTask === webSocketTask else { return false }
            isOpen = false
            pingTask?.cancel()
            pingTask = nil
            socketTask = nil
            return true
        }
        guard shouldEmit else { return }
        let reasonText = reason.flatMap { String(data: $0, encoding: .utf8) }
        continuation.yield(.closed(reasonText))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let wsTask = task as? URLSessionWebSocketTask, let error else { return }
        let currentGeneration: UInt64? = lock.withLock {
            guard socketTask === wsTask else { return nil }
            return generation
        }
        if let currentGeneration {
            handleFailure(for: wsTask, generation: currentGeneration, reason: error.localizedDescription)
        }
    }

    // MARK: - Private

    private func receiveNext(from task: URLSessionWebSocketTask, generation expectedGeneration: UInt64) {
        task.receive { [weak self] result in
            guard let self else { return }
            let stillActive: Bool = self.lock.withLock {
                self.generation == expectedGeneration && self.socketTask === task
            }
            guard stillActive else { return }

            switch result {
            case let .success(message):
                switch message {
                case let .string(text):
                    self.continuation.yield(.textReceived(text))
                case let .data(data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.continuation.yield(.textReceived(text))
                    }
                @unknown default:
                    break
                }
                self.receiveNext(from: task, generation: expectedGeneration)

            case let .failure(error):
                self.handleFailure(
                    for: task,
                    generation: expectedGeneration,
                    reason: error.localizedDescription
                )
            }
        }
    }

    private func startPingLoop(for task: URLSessionWebSocketTask, generation expectedGeneration: UInt64) {
        let interval = pingIntervalNanoseconds
        let newPingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled, let self else { return }
                let stillActive: Bool = self.lock.withLock {
                    self.generation == expectedGeneration && self.socketTask === task && self.isOpen
                }
                guard stillActive else { return }

                let pingError: Error? = await withCheckedContinuation { continuation in
                    task.sendPing { error in
                        continuation.resume(returning: error)
                    }
                }
                if let pingError {
                    self.handleFailure(
                        for: task,
                        generation: expectedGeneration,
                        reason: pingError.localizedDescription
                    )
                    return
                }
            }
        }
        lock.withLock {
            pingTask?.cancel()
            pingTask = newPingTask
        }
    }

    private func handleFailure(
        for task: URLSessionWebSocketTask,
        generation expectedGeneration: UInt64,
        reason: String?
    ) {
        let shouldEmit: Bool = lock.withLock {
            guard generation == expectedGeneration, socketTask === task else { return false }
            isOpen = false
            pingTask?.cancel()
            pingTask = nil
            socketTask = nil
            return true
        }
        guard shouldEmit else { return }
        task.cancel(with: .goingAway, reason: nil)
        continuation.yield(.failed(reason))
    }
}
