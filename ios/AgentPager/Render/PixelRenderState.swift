import Foundation

public struct PixelRenderState: Equatable, Sendable {
    public var lifecycle: AgentLifecycle
    public var activity: AgentActivity?
    public var revision: Int64
    public var changedAtNanos: UInt64

    public init(
        lifecycle: AgentLifecycle = .idle,
        activity: AgentActivity? = nil,
        revision: Int64 = 0,
        changedAtNanos: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) {
        self.lifecycle = lifecycle
        self.activity = activity
        self.revision = revision
        self.changedAtNanos = changedAtNanos
    }

    public func requiresMotionRestart(from previous: PixelRenderState) -> Bool {
        lifecycle != previous.lifecycle
            || activity != previous.activity
            || revision != previous.revision
    }
}
