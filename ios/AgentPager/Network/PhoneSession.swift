import Foundation

public enum LinkState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
}

public struct PairingSummary: Equatable, Sendable {
    public let serviceID: String
    public let host: String
    public let port: Int

    public init(serviceID: String, host: String, port: Int) {
        self.serviceID = serviceID
        self.host = host
        self.port = port
    }
}

public enum PhoneSessionProblem: Equatable, Sendable {
    case invalidPairing
    case unsupportedVersion
    case invalidEndpoint
    case invalidSecret
    case notPaired
    case notConnected
    case credentialFailure
    case sequenceFailure
    case transportFailure
    case protocolFailure
}

public enum PairingOutcome: Equatable, Sendable {
    case connecting
    case rejected(PhoneSessionProblem)
}

public enum ControlSubmission: Equatable, Sendable {
    case queued(String)
    case rejected(PhoneSessionProblem)
}

public enum ControlDelivery: Equatable, Sendable {
    case pending(submittedAt: Int64)
    case acknowledged(result: ControlResult, reason: String?)
    case timedOut
    case sendFailed
}

public struct PhoneSessionState: Equatable, Sendable {
    public var pairing: PairingSummary?
    public var link: LinkState
    public var snapshot: StateSnapshotPayload
    public var controls: [String: ControlDelivery]
    public var problem: PhoneSessionProblem?

    public init(
        pairing: PairingSummary? = nil,
        link: LinkState = .disconnected,
        snapshot: StateSnapshotPayload = StateSnapshotPayload(),
        controls: [String: ControlDelivery] = [:],
        problem: PhoneSessionProblem? = nil
    ) {
        self.pairing = pairing
        self.link = link
        self.snapshot = snapshot
        self.controls = controls
        self.problem = problem
    }
}

protocol PhoneCredentialStore: Sendable {
    func load() async throws -> PairingPayload?
    func save(_ pairing: PairingPayload) async throws
    func clear() async throws
    func reserveNextSequence() async throws -> UInt64
}

protocol PhoneSession: Sendable {
    var states: AsyncStream<PhoneSessionState> { get }
    func currentState() async -> PhoneSessionState
    func start() async
    func pair(_ encodedPairing: String) async -> PairingOutcome
    func control(taskID: String, action: ControlAction, value: String?) async -> ControlSubmission
    func unpair() async
    func close() async
}

actor DefaultPhoneSession: PhoneSession {
    nonisolated let states: AsyncStream<PhoneSessionState>
    private let stateContinuation: AsyncStream<PhoneSessionState>.Continuation

    private let credentialStore: PhoneCredentialStore
    private let transport: PhoneSessionTransport
    private let deviceID: String
    private let now: @Sendable () -> Int64
    private let requestIDGenerator: @Sendable () -> String
    private let nonceGenerator: @Sendable () -> String
    private let wait: @Sendable (Int64) async throws -> Void
    private let acknowledgmentTimeoutMillis: Int64

    private var state = PhoneSessionState()
    private var controlOrder: [String] = []
    private var pairing: PairingPayload?
    private var started = false
    private var stopped = false
    private var retryCount = 0
    private var reconnectTask: Task<Void, Never>?
    private var transportEventTask: Task<Void, Never>?
    private var lastSnapshotSentAt: Int64 = .min
    private var lastSnapshotMessageID: String?
    private var timeoutTasks: [String: Task<Void, Never>] = [:]

    private static let maxControlHistory = 50

    init(
        credentialStore: PhoneCredentialStore,
        transport: PhoneSessionTransport,
        deviceID: String,
        now: @escaping @Sendable () -> Int64 = Clock.nowMillis,
        requestID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        nonce: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        wait: @escaping @Sendable (Int64) async throws -> Void = { millis in
            try await Task.sleep(nanoseconds: UInt64(max(0, millis)) * 1_000_000)
        },
        acknowledgmentTimeoutMillis: Int64 = 15_000
    ) {
        self.credentialStore = credentialStore
        self.transport = transport
        self.deviceID = deviceID
        self.now = now
        self.requestIDGenerator = requestID
        self.nonceGenerator = nonce
        self.wait = wait
        self.acknowledgmentTimeoutMillis = acknowledgmentTimeoutMillis

        var capturedContinuation: AsyncStream<PhoneSessionState>.Continuation!
        self.states = AsyncStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            capturedContinuation = continuation
        }
        self.stateContinuation = capturedContinuation
        capturedContinuation.yield(PhoneSessionState())
    }

    func currentState() -> PhoneSessionState {
        state
    }

    func start() async {
        guard !started else { return }
        started = true
        stopped = false
        ensureTransportLoopStarted()

        let restored: PairingPayload?
        do {
            restored = try await credentialStore.load()
        } catch {
            try? await credentialStore.clear()
            updateState {
                $0.problem = .credentialFailure
            }
            return
        }

        if let restored, validatePairing(restored) != nil {
            try? await credentialStore.clear()
            replaceState(PhoneSessionState(problem: .credentialFailure))
            return
        }

        pairing = restored
        if let restored {
            updateState {
                $0.pairing = restored.summary
                $0.problem = nil
            }
            connectLocked(restored)
        } else {
            replaceState(PhoneSessionState())
        }
    }

    func pair(_ encodedPairing: String) async -> PairingOutcome {
        let trimmed = encodedPairing.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PairingPayload.self, from: data) else {
            return .rejected(.invalidPairing)
        }
        if let problem = validatePairing(decoded) {
            return .rejected(problem)
        }

        do {
            try await credentialStore.save(decoded)
        } catch {
            return .rejected(.credentialFailure)
        }

        ensureTransportLoopStarted()
        stopped = false
        started = true
        reconnectTask?.cancel()
        reconnectTask = nil
        transport.disconnect()
        pairing = decoded
        retryCount = 0
        lastSnapshotSentAt = .min
        lastSnapshotMessageID = nil
        replaceState(
            PhoneSessionState(
                pairing: decoded.summary,
                link: .connecting
            )
        )
        connectLocked(decoded)
        return .connecting
    }

    func control(
        taskID: String,
        action: ControlAction,
        value: String? = nil
    ) async -> ControlSubmission {
        guard let currentPairing = pairing else {
            return .rejected(.notPaired)
        }
        guard state.link == .connected else {
            return .rejected(.notConnected)
        }

        let sequence: UInt64
        do {
            sequence = try await credentialStore.reserveNextSequence()
        } catch {
            return .rejected(.sequenceFailure)
        }

        let id = requestIDGenerator()
        let unsigned = SignedControlEnvelope(
            messageId: id,
            sentAt: now(),
            deviceId: deviceID,
            sequence: sequence,
            nonce: nonceGenerator(),
            payload: ControlPayload(taskID: taskID, action: action, value: value),
            signature: ""
        )

        guard let secret = Data(base64Encoded: currentPairing.secret), !secret.isEmpty else {
            return .rejected(.invalidSecret)
        }

        let signed: SignedControlEnvelope
        let encodedText: String
        do {
            let signature = try ControlSigner.sign(unsigned, secret: secret)
            var copy = unsigned
            copy.signature = signature
            signed = copy
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let data = try encoder.encode(signed)
            guard let text = String(data: data, encoding: .utf8) else {
                return .rejected(.protocolFailure)
            }
            encodedText = text
        } catch {
            return .rejected(.protocolFailure)
        }

        updateControl(id, delivery: .pending(submittedAt: unsigned.sentAt))
        guard transport.send(encodedText) else {
            updateControl(id, delivery: .sendFailed)
            return .rejected(.transportFailure)
        }

        let timeoutMillis = acknowledgmentTimeoutMillis
        let waitFn = wait
        timeoutTasks[id] = Task { [weak self] in
            do {
                try await waitFn(timeoutMillis)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.markControlTimedOutIfPending(id)
        }
        return .queued(id)
    }

    func unpair() async {
        stopped = true
        reconnectTask?.cancel()
        reconnectTask = nil
        timeoutTasks.values.forEach { $0.cancel() }
        timeoutTasks.removeAll()
        transport.disconnect()

        do {
            try await credentialStore.clear()
        } catch {
            stopped = false
            updateState {
                $0.link = .disconnected
                $0.problem = .credentialFailure
            }
            return
        }

        pairing = nil
        retryCount = 0
        lastSnapshotSentAt = .min
        lastSnapshotMessageID = nil
        controlOrder.removeAll()
        replaceState(PhoneSessionState())
    }

    func close() async {
        stopped = true
        reconnectTask?.cancel()
        reconnectTask = nil
        timeoutTasks.values.forEach { $0.cancel() }
        timeoutTasks.removeAll()
        transportEventTask?.cancel()
        transportEventTask = nil
        transport.close()
        stateContinuation.finish()
    }

    // MARK: - Transport Handling

    private func ensureTransportLoopStarted() {
        guard transportEventTask == nil else { return }
        let stream = transport.events
        transportEventTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled else { break }
                await self?.acceptTransportEvent(event)
            }
        }
    }

    private func acceptTransportEvent(_ event: TransportEvent) {
        switch event {
        case .opened:
            retryCount = 0
            reconnectTask?.cancel()
            reconnectTask = nil
            updateState {
                $0.link = .connected
                $0.problem = nil
            }
        case let .textReceived(text):
            acceptMessage(text)
        case .closed, .failed:
            disconnectAndRetry()
        }
    }

    private func acceptMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let header = try? JSONDecoder().decode(IncomingHeader.self, from: data) else {
            updateState { $0.problem = .protocolFailure }
            return
        }
        guard header.version == 1 else {
            updateState { $0.problem = .protocolFailure }
            return
        }

        switch header.type {
        case "state.snapshot":
            if header.sentAt < lastSnapshotSentAt || header.messageId == lastSnapshotMessageID {
                return
            }
            guard let envelope = try? JSONDecoder().decode(StateEnvelope.self, from: data) else {
                updateState { $0.problem = .protocolFailure }
                return
            }
            lastSnapshotSentAt = header.sentAt
            lastSnapshotMessageID = header.messageId
            updateState {
                $0.snapshot = envelope.payload
                $0.problem = nil
            }

        case "control.ack":
            guard let envelope = try? JSONDecoder().decode(ControlAckEnvelope.self, from: data) else {
                updateState { $0.problem = .protocolFailure }
                return
            }
            let ack = envelope.payload
            let matchedKey = resolvePendingControlKey(for: ack.requestID)
            guard let matchedKey else { return }
            timeoutTasks.removeValue(forKey: matchedKey)?.cancel()
            updateControl(
                matchedKey,
                delivery: .acknowledged(result: ack.result, reason: ack.reason)
            )

        default:
            break
        }
    }

    private func resolvePendingControlKey(for requestID: String) -> String? {
        if case .pending = state.controls[requestID] {
            return requestID
        }
        let lowered = requestID.lowercased()
        for (key, delivery) in state.controls {
            if case .pending = delivery, key.lowercased() == lowered {
                return key
            }
        }
        return nil
    }

    private func connectLocked(_ value: PairingPayload) {
        updateState { $0.link = .connecting }
        transport.connect(to: PhoneEndpoint(host: value.host, port: value.port))
    }

    private func disconnectAndRetry() {
        updateState {
            $0.link = .disconnected
            $0.problem = .transportFailure
        }
        guard !stopped, pairing != nil, reconnectTask == nil else {
            return
        }
        let exponent = min(retryCount, 5)
        retryCount += 1
        let waitMillis = min(Int64(30_000), Int64(1_000) << exponent)
        let waitFn = wait
        reconnectTask = Task { [weak self] in
            do {
                try await waitFn(waitMillis)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.attemptReconnectAfterDelay()
        }
    }

    private func attemptReconnectAfterDelay() {
        reconnectTask = nil
        guard !stopped, let currentPairing = pairing else { return }
        connectLocked(currentPairing)
    }

    private func markControlTimedOutIfPending(_ id: String) {
        if case .pending = state.controls[id] {
            updateControl(id, delivery: .timedOut)
        }
        timeoutTasks.removeValue(forKey: id)
    }

    private func updateControl(_ requestID: String, delivery: ControlDelivery) {
        var controls = state.controls
        if controls[requestID] == nil {
            controlOrder.append(requestID)
        }
        controls[requestID] = delivery
        while controls.count > Self.maxControlHistory, let oldest = controlOrder.first {
            controlOrder.removeFirst()
            controls.removeValue(forKey: oldest)
        }
        updateState { $0.controls = controls }
    }

    private func validatePairing(_ value: PairingPayload) -> PhoneSessionProblem? {
        if value.version != 1 { return .unsupportedVersion }
        if value.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || value.port < 1
            || value.port > 65_535 {
            return .invalidEndpoint
        }
        let trimmedSecret = value.secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSecret.isEmpty,
              let decodedSecret = Data(base64Encoded: trimmedSecret),
              !decodedSecret.isEmpty else {
            return .invalidSecret
        }
        return nil
    }

    private func updateState(_ mutate: (inout PhoneSessionState) -> Void) {
        mutate(&state)
        stateContinuation.yield(state)
    }

    private func replaceState(_ newState: PhoneSessionState) {
        state = newState
        stateContinuation.yield(state)
    }

    private struct IncomingHeader: Decodable {
        let version: Int
        let messageId: String
        let type: String
        let sentAt: Int64
    }

    private struct ControlAckEnvelope: Decodable {
        let payload: ControlAckPayload
    }
}

private extension PairingPayload {
    var summary: PairingSummary {
        PairingSummary(serviceID: serviceID, host: host, port: port)
    }
}
