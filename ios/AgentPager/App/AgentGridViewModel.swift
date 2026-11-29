import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AgentGridViewModel {
    private static let terminalModeKey = "agentgrid.terminal.mode"

    private(set) var pairing: PairingSummary?
    private(set) var linkState: LinkState = .disconnected
    private(set) var taskProjection: TaskDashboardProjection = .empty()
    private(set) var usage: UsageSnapshot?
    private(set) var pendingRequests: [PendingRequest] = []
    private(set) var pairingError: String?
    private(set) var terminalMode: Bool
    private(set) var soundEnabled: Bool

    var focusedTask: TaskSnapshot? {
        taskProjection.focusedTask
    }

    private let defaults: UserDefaults
    private let phoneSession: PhoneSession
    private let soundEngine: SoundEngine
    private let soundTracker = TaskSoundTracker()
    private var latestSnapshot = StateSnapshotPayload()
    private var sessionTask: Task<Void, Never>?
    private var dashboardTransitionTask: Task<Void, Never>?
    private var hasStarted = false

    init(
        phoneSession: PhoneSession? = nil,
        soundEngine: SoundEngine = SoundEngine(),
        defaults: UserDefaults = .standard
    ) {
        self.defaults = defaults
        self.soundEngine = soundEngine
        if defaults.object(forKey: Self.terminalModeKey) == nil {
            self.terminalMode = true
        } else {
            self.terminalMode = defaults.bool(forKey: Self.terminalModeKey)
        }
        self.soundEnabled = soundEngine.isEnabled

        if let phoneSession {
            self.phoneSession = phoneSession
        } else {
            let store = KeychainPairingStore()
            let vendorID = UIDevice.current.identifierForVendor?.uuidString
            let deviceID = store.loadOrCreateDeviceID(fallback: vendorID)
            let transport = URLSessionWebSocketTransport()
            self.phoneSession = DefaultPhoneSession(
                credentialStore: store,
                transport: transport,
                deviceID: deviceID
            )
        }
    }

    func start(launchArguments: [String] = ProcessInfo.processInfo.arguments) {
        guard !hasStarted else { return }
        hasStarted = true
        applyIdleTimerPolicy()

        sessionTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.phoneSession.states
            for await session in stream {
                guard !Task.isCancelled else { break }
                self.apply(session)
            }
        }

        Task { [weak self] in
            guard let self else { return }
            await self.phoneSession.start()
            await self.handleLaunchArguments(launchArguments)
        }
    }

    func pair(_ text: String) {
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.phoneSession.pair(text)
            switch outcome {
            case .connecting:
                self.pairingError = nil
            case let .rejected(problem):
                self.pairingError = Self.pairingErrorMessage(for: problem)
            }
        }
    }

    func unpair() {
        Task { [weak self] in
            await self?.phoneSession.unpair()
        }
    }

    func control(taskID: String, action: ControlAction, value: String? = nil) {
        Task { [weak self] in
            _ = await self?.phoneSession.control(taskID: taskID, action: action, value: value)
        }
    }

    func focus(_ taskID: String) {
        taskProjection = taskProjection.focusing(taskID)
    }

    func toggleDashboard() {
        dashboardTransitionTask?.cancel()
        dashboardTransitionTask = nil
        taskProjection = taskProjection.togglingDashboard()
    }

    func setTerminalMode(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.terminalModeKey)
        terminalMode = enabled
        applyIdleTimerPolicy()
    }

    func setSoundEnabled(_ enabled: Bool) {
        soundEngine.setEnabled(enabled)
        soundEnabled = enabled
    }

    func handleIncomingURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return
        }
        if let raw = items.first(where: { $0.name == "pairing" })?.value {
            pair(raw)
        } else if let encoded = items.first(where: { $0.name == "pairingBase64" })?.value,
                  let data = Data(base64Encoded: encoded),
                  let decoded = String(data: data, encoding: .utf8) {
            pair(decoded)
        }
    }

    func shutdown() {
        dashboardTransitionTask?.cancel()
        sessionTask?.cancel()
        soundEngine.close()
        Task { [phoneSession] in
            await phoneSession.close()
        }
    }

    // MARK: - Private

    private func handleLaunchArguments(_ arguments: [String]) async {
        if arguments.contains("--unpair") {
            await phoneSession.unpair()
        }
        if let index = arguments.firstIndex(of: "--pairing"),
           arguments.indices.contains(index + 1) {
            pair(arguments[index + 1])
        } else if let index = arguments.firstIndex(of: "--pairing-base64"),
                  arguments.indices.contains(index + 1),
                  let data = Data(base64Encoded: arguments[index + 1]),
                  let decoded = String(data: data, encoding: .utf8) {
            pair(decoded)
        }
    }

    private func apply(_ session: PhoneSessionState) {
        let snapshotChanged = latestSnapshot != session.snapshot
        latestSnapshot = session.snapshot

        let projection: TaskDashboardProjection
        if snapshotChanged {
            projection = TaskDashboardProjector.project(
                snapshot: session.snapshot,
                previous: taskProjection,
                now: Clock.nowMillis()
            )
        } else {
            projection = taskProjection
        }

        pairing = session.pairing
        linkState = session.link
        taskProjection = projection
        usage = session.snapshot.usage
        pendingRequests = session.snapshot.pendingRequests

        if snapshotChanged {
            scheduleDashboardTransition(for: projection)
            if let cue = soundTracker.nextCue(
                tasks: projection.orderedTasks,
                soundEnabled: soundEnabled
            ) {
                soundEngine.play(cue)
            }
        }
    }

    private func scheduleDashboardTransition(for projection: TaskDashboardProjection) {
        dashboardTransitionTask?.cancel()
        dashboardTransitionTask = nil
        guard projection.manualDashboardOverride == nil,
              let transitionAt = projection.nextDashboardAt else {
            return
        }

        dashboardTransitionTask = Task { [weak self] in
            let delayMillis = max(Int64(0), transitionAt - Clock.nowMillis())
            try? await Task.sleep(nanoseconds: UInt64(delayMillis) * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            let refreshed = TaskDashboardProjector.project(
                snapshot: self.latestSnapshot,
                previous: self.taskProjection,
                now: Clock.nowMillis()
            )
            self.taskProjection = refreshed
            self.scheduleDashboardTransition(for: refreshed)
        }
    }

    private func applyIdleTimerPolicy() {
        UIApplication.shared.isIdleTimerDisabled = terminalMode
    }

    static func pairingErrorMessage(for problem: PhoneSessionProblem) -> String {
        switch problem {
        case .invalidPairing: "二维码内容不是有效的 AgentPager 配对信息"
        case .unsupportedVersion: "配对信息版本不受支持"
        case .invalidEndpoint: "配对地址或端口无效"
        case .invalidSecret: "配对密钥无效"
        case .credentialFailure: "无法安全保存配对信息"
        default: "无法建立 AgentPager 配对"
        }
    }
}
