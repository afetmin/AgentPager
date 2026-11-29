import Foundation
import XCTest
@testable import AgentPager

final class PhoneSessionTests: XCTestCase {
    private let secret = Data(repeating: 0x42, count: 32)

    func testStartRestoresPairingAndConnectsToSavedEndpoint() async {
        let fixture = makeFixture(pairing: samplePairing())
        await fixture.session.start()

        let connectingState = await fixture.session.currentState()
        XCTAssertEqual(connectingState.link, .connecting)
        XCTAssertEqual(
            connectingState.pairing,
            PairingSummary(serviceID: "bridge", host: "127.0.0.1", port: 8765)
        )
        XCTAssertEqual(fixture.transport.connections, [PhoneEndpoint(host: "127.0.0.1", port: 8765)])

        fixture.transport.emit(.opened)
        await waitUntil { await fixture.session.currentState().link == .connected }

        let connectedState = await fixture.session.currentState()
        XCTAssertEqual(connectedState.link, .connected)
        await fixture.close()
    }

    func testCorruptedCredentialsFailClosedAndClearStore() async {
        let fixture = makeFixture(pairing: samplePairing())
        fixture.credentials.loadFails = true

        await fixture.session.start()
        let state = await fixture.session.currentState()

        XCTAssertEqual(state.problem, .credentialFailure)
        XCTAssertTrue(fixture.credentials.cleared)
        XCTAssertTrue(fixture.transport.connections.isEmpty)
        await fixture.close()
    }

    func testPairSavesCredentialsBeforeConnectingAndValidatesEndpoint() async throws {
        let fixture = makeFixture()
        await fixture.session.start()

        var invalidPairing = samplePairing()
        invalidPairing.port = 0
        let invalidJSON = String(data: try JSONEncoder().encode(invalidPairing), encoding: .utf8)!
        let validJSON = String(data: try JSONEncoder().encode(samplePairing()), encoding: .utf8)!

        let invalidOutcome = await fixture.session.pair(invalidJSON)
        let acceptedOutcome = await fixture.session.pair(validJSON)

        XCTAssertEqual(invalidOutcome, .rejected(.invalidEndpoint))
        XCTAssertEqual(acceptedOutcome, .connecting)
        XCTAssertEqual(fixture.log.entries, ["保存凭据", "连接端点"])
        await fixture.close()
    }

    func testControlConsumesSequenceSignsAndCorrelatesCaseInsensitiveAck() async throws {
        let fixture = await makeConnectedFixture()

        let submission = await fixture.session.control(taskID: "task-1", action: .approve)
        guard case let .queued(requestID) = submission else {
            XCTFail("Expected queued control submission")
            return
        }

        let sentText = try XCTUnwrap(fixture.transport.sentTexts.first)
        let envelope = try JSONDecoder().decode(SignedControlEnvelope.self, from: Data(sentText.utf8))
        XCTAssertEqual(envelope.sequence, 1)
        XCTAssertEqual(envelope.messageId, "request-1")
        XCTAssertEqual(envelope.nonce, "nonce-1")

        var unsigned = envelope
        unsigned.signature = ""
        XCTAssertEqual(envelope.signature, try ControlSigner.sign(unsigned, secret: secret))

        let pendingState = await fixture.session.currentState()
        if case .pending = pendingState.controls[requestID] {
            // expected
        } else {
            XCTFail("Expected pending control delivery")
        }

        // 模拟 macOS 端返回大写 requestID，验证大小写无关关联。
        fixture.transport.emit(
            .textReceived(
                """
                {
                  "version": 1,
                  "messageId": "ack-1",
                  "type": "control.ack",
                  "sentAt": 1100,
                  "payload": {
                    "requestID": "\(requestID.uppercased())",
                    "result": "accepted"
                  }
                }
                """
            )
        )
        await waitUntil {
            await fixture.session.currentState().controls[requestID] == .acknowledged(result: .accepted, reason: nil)
        }

        let acked = await fixture.session.currentState().controls[requestID]
        XCTAssertEqual(acked, .acknowledged(result: .accepted, reason: nil))
        await fixture.close()
    }

    func testSendFailureStillBurnsSequenceAndNextIncrements() async throws {
        let fixture = await makeConnectedFixture()
        fixture.transport.sendAccepted = false

        let failed = await fixture.session.control(taskID: "task-1", action: .deny)
        fixture.transport.sendAccepted = true
        let queued = await fixture.session.control(taskID: "task-1", action: .approve)
        let secondText = try XCTUnwrap(fixture.transport.sentTexts.last)
        let secondEnvelope = try JSONDecoder().decode(SignedControlEnvelope.self, from: Data(secondText.utf8))

        XCTAssertEqual(failed, .rejected(.transportFailure))
        if case .queued = queued {
            // expected
        } else {
            XCTFail("Expected queued submission")
        }
        XCTAssertEqual(secondEnvelope.sequence, 2)
        XCTAssertEqual(fixture.credentials.sequence, 2)
        await fixture.close()
    }

    func testUnpairAndRepairPreservesMonotonicSequence() async throws {
        let fixture = await makeConnectedFixture()
        _ = await fixture.session.control(taskID: "task-1", action: .approve)

        await fixture.session.unpair()
        let validJSON = String(data: try JSONEncoder().encode(samplePairing()), encoding: .utf8)!
        _ = await fixture.session.pair(validJSON)
        fixture.transport.emit(.opened)
        await waitUntil { await fixture.session.currentState().link == .connected }

        _ = await fixture.session.control(taskID: "task-2", action: .deny)
        let lastText = try XCTUnwrap(fixture.transport.sentTexts.last)
        let envelope = try JSONDecoder().decode(SignedControlEnvelope.self, from: Data(lastText.utf8))
        XCTAssertEqual(envelope.sequence, 2)
        await fixture.close()
    }

    func testOutOfOrderAndDuplicateSnapshotsDoNotRegressState() async throws {
        let fixture = await makeConnectedFixture()
        fixture.transport.emit(.textReceived(try snapshotEnvelope(messageID: "new", sentAt: 200, taskID: "new-task")))
        await waitUntil { await fixture.session.currentState().snapshot.tasks.map(\.id) == ["new-task"] }

        fixture.transport.emit(.textReceived(try snapshotEnvelope(messageID: "old", sentAt: 100, taskID: "old-task")))
        fixture.transport.emit(.textReceived(try snapshotEnvelope(messageID: "new", sentAt: 300, taskID: "duplicate-task")))
        try? await Task.sleep(for: .milliseconds(50))

        let taskIDs = await fixture.session.currentState().snapshot.tasks.map(\.id)
        XCTAssertEqual(taskIDs, ["new-task"])
        await fixture.close()
    }

    func testUnacknowledgedControlTimesOutAndLateAckDoesNotOverride() async {
        let fixture = await makeConnectedFixture(acknowledgmentTimeoutMillis: 40)
        let submission = await fixture.session.control(taskID: "task-1", action: .interrupt)
        guard case let .queued(requestID) = submission else {
            XCTFail("Expected queued submission")
            return
        }

        await waitUntil { await fixture.session.currentState().controls[requestID] == .timedOut }

        fixture.transport.emit(
            .textReceived(
                """
                {
                  "version": 1,
                  "messageId": "late-ack",
                  "type": "control.ack",
                  "sentAt": 20000,
                  "payload": {
                    "requestID": "\(requestID)",
                    "result": "accepted"
                  }
                }
                """
            )
        )
        try? await Task.sleep(for: .milliseconds(40))

        let delivery = await fixture.session.currentState().controls[requestID]
        XCTAssertEqual(delivery, .timedOut)
        await fixture.close()
    }

    func testDisconnectSchedulesSingleReconnectAndUnpairClearsSession() async {
        let fixture = await makeConnectedFixture(reconnectWaitOverrideMillis: 60)
        fixture.transport.emit(.failed("网络断开"))
        fixture.transport.emit(.closed("重复回调"))
        await waitUntil { await fixture.session.currentState().link == .disconnected }

        XCTAssertEqual(fixture.transport.connections.count, 1)
        await waitUntil { fixture.transport.connections.count == 2 }
        XCTAssertEqual(fixture.transport.connections.count, 2)

        await fixture.session.unpair()
        let finalState = await fixture.session.currentState()
        XCTAssertTrue(fixture.credentials.cleared)
        XCTAssertEqual(finalState, PhoneSessionState())
        XCTAssertFalse(fixture.transport.connected)
        await fixture.close()
    }

    // MARK: - Helpers

    private func makeConnectedFixture(
        acknowledgmentTimeoutMillis: Int64 = 15_000,
        reconnectWaitOverrideMillis: Int64? = nil
    ) async -> SessionFixture {
        let fixture = makeFixture(
            pairing: samplePairing(),
            acknowledgmentTimeoutMillis: acknowledgmentTimeoutMillis,
            reconnectWaitOverrideMillis: reconnectWaitOverrideMillis
        )
        await fixture.session.start()
        fixture.transport.emit(.opened)
        await waitUntil { await fixture.session.currentState().link == .connected }
        return fixture
    }

    private func makeFixture(
        pairing: PairingPayload? = nil,
        acknowledgmentTimeoutMillis: Int64 = 15_000,
        reconnectWaitOverrideMillis: Int64? = nil
    ) -> SessionFixture {
        let log = OperationLog()
        let credentials = InMemoryCredentialStore(pairing: pairing, log: log)
        let transport = InMemoryTransport(log: log)
        let counter = AtomicCounter()
        let session = DefaultPhoneSession(
            credentialStore: credentials,
            transport: transport,
            deviceID: "ios-test",
            now: { 1_000 },
            requestID: { "request-\(counter.nextRequest())" },
            nonce: { "nonce-\(counter.current())" },
            wait: { millis in
                let actual = reconnectWaitOverrideMillis ?? millis
                try await Task.sleep(nanoseconds: UInt64(max(1, actual)) * 1_000_000)
            },
            acknowledgmentTimeoutMillis: acknowledgmentTimeoutMillis
        )
        return SessionFixture(session: session, credentials: credentials, transport: transport, log: log)
    }

    private func samplePairing() -> PairingPayload {
        PairingPayload(
            version: 1,
            serviceID: "bridge",
            host: "127.0.0.1",
            port: 8765,
            secret: secret.base64EncodedString()
        )
    }

    private func snapshotEnvelope(messageID: String, sentAt: Int64, taskID: String) throws -> String {
        let envelope = StateEnvelope(
            version: 1,
            messageId: messageID,
            type: "state.snapshot",
            sentAt: sentAt,
            payload: StateSnapshotPayload(
                tasks: [
                    TaskSnapshot(
                        id: taskID,
                        source: .codexCLI,
                        projectName: "AgentGrid",
                        lifecycle: .running,
                        startedAt: 0,
                        updatedAt: sentAt
                    ),
                ]
            )
        )
        let data = try JSONEncoder().encode(envelope)
        return String(data: data, encoding: .utf8)!
    }

    private func waitUntil(
        timeoutMillis: Int = 2_000,
        condition: @escaping () async -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(Double(timeoutMillis) / 1_000.0)
        while Date() < deadline {
            if await condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private struct SessionFixture {
    let session: DefaultPhoneSession
    let credentials: InMemoryCredentialStore
    let transport: InMemoryTransport
    let log: OperationLog

    func close() async {
        await session.close()
    }
}

private final class OperationLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var entries: [String] {
        lock.withLock { storage }
    }

    func append(_ value: String) {
        lock.withLock { storage.append(value) }
    }
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func nextRequest() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }

    func current() -> Int {
        lock.withLock { value }
    }
}

private final class InMemoryCredentialStore: PhoneCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private let log: OperationLog
    private var pairing: PairingPayload?
    private var _sequence: UInt64 = 0
    private var _cleared = false
    private var _loadFails = false

    init(pairing: PairingPayload?, log: OperationLog) {
        self.pairing = pairing
        self.log = log
    }

    var sequence: UInt64 { lock.withLock { _sequence } }
    var cleared: Bool { lock.withLock { _cleared } }
    var loadFails: Bool {
        get { lock.withLock { _loadFails } }
        set { lock.withLock { _loadFails = newValue } }
    }

    func load() async throws -> PairingPayload? {
        try lock.withLock {
            if _loadFails { throw PairingStoreError.corruptData }
            return pairing
        }
    }

    func save(_ pairing: PairingPayload) async throws {
        lock.withLock {
            log.append("保存凭据")
            self.pairing = pairing
        }
    }

    func clear() async throws {
        lock.withLock {
            _cleared = true
            pairing = nil
        }
    }

    func reserveNextSequence() async throws -> UInt64 {
        lock.withLock {
            _sequence += 1
            return _sequence
        }
    }
}

private final class InMemoryTransport: PhoneSessionTransport, @unchecked Sendable {
    let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let lock = NSLock()
    private let log: OperationLog

    private var _connections: [PhoneEndpoint] = []
    private var _sentTexts: [String] = []
    private var _sendAccepted = true
    private var _connected = false

    init(log: OperationLog) {
        self.log = log
        var captured: AsyncStream<TransportEvent>.Continuation!
        self.events = AsyncStream { captured = $0 }
        self.continuation = captured
    }

    var connections: [PhoneEndpoint] { lock.withLock { _connections } }
    var sentTexts: [String] { lock.withLock { _sentTexts } }
    var connected: Bool { lock.withLock { _connected } }
    var sendAccepted: Bool {
        get { lock.withLock { _sendAccepted } }
        set { lock.withLock { _sendAccepted = newValue } }
    }

    func connect(to endpoint: PhoneEndpoint) {
        lock.withLock {
            log.append("连接端点")
            _connections.append(endpoint)
            _connected = true
        }
    }

    func send(_ text: String) -> Bool {
        lock.withLock {
            _sentTexts.append(text)
            return _sendAccepted
        }
    }

    func disconnect() {
        lock.withLock { _connected = false }
    }

    func close() {
        continuation.finish()
    }

    func emit(_ event: TransportEvent) {
        continuation.yield(event)
    }
}
