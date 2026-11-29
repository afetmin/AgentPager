import SwiftUI

private struct PixelRenderKey: Equatable {
    let lifecycle: AgentLifecycle
    let activity: AgentActivity?
    let revision: Int64
}

private struct PixelRenderedFrame {
    let samples: [PixelSample]
    let colorHex: UInt32
}

private struct PixelFrameTransition {
    let source: PixelRenderedFrame
    let startedAt: Date
}

/// 任务行与状态面板中的 3×3 像素核心视图。
/// 每个格子具有独立的连续强度、位移、缩放与三层硬边 Bloom。
struct PixelCoreView: View {
    let lifecycle: AgentLifecycle
    let activity: AgentActivity?
    let revision: Int64
    let compact: Bool
    let accessibilityLabelText: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changedAt = Date.now
    @State private var transition: PixelFrameTransition?
    @State private var animationSettled = false

    init(
        lifecycle: AgentLifecycle,
        activity: AgentActivity? = nil,
        revision: Int64 = 0,
        compact: Bool = false,
        accessibilityLabelText: String? = nil
    ) {
        self.lifecycle = lifecycle
        self.activity = activity
        self.revision = revision
        self.compact = compact
        self.accessibilityLabelText = accessibilityLabelText ?? "任务状态 \(lifecycle.displayTitle)"
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: frameInterval, paused: isPaused)) { context in
            let frame = renderedFrame(
                for: renderKey,
                startedAt: changedAt,
                at: context.date,
                transition: transition
            )
            Canvas(rendersAsynchronously: false) { graphics, size in
                draw(
                    in: &graphics,
                    size: size,
                    frame: frame,
                    elapsed: elapsed(at: context.date, startedAt: changedAt, lifecycle: lifecycle)
                )
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .onChange(of: renderKey) { oldKey, _ in
            let now = Date.now
            if !reduceMotion {
                let source = renderedFrame(
                    for: oldKey,
                    startedAt: changedAt,
                    at: now,
                    transition: transition
                )
                transition = PixelFrameTransition(source: source, startedAt: now)
            } else {
                transition = nil
            }
            changedAt = now
            animationSettled = false
        }
        .onChange(of: reduceMotion) {
            if reduceMotion {
                transition = nil
            }
        }
        .task(id: renderKey) {
            guard isFiniteLifecycle(lifecycle) else {
                animationSettled = false
                return
            }
            animationSettled = false
            try? await Task.sleep(for: .milliseconds(1_280))
            if !Task.isCancelled {
                animationSettled = true
            }
        }
    }

    private var renderKey: PixelRenderKey {
        PixelRenderKey(
            lifecycle: lifecycle,
            activity: activity,
            revision: revision
        )
    }

    private var isPaused: Bool {
        reduceMotion || (isFiniteLifecycle(lifecycle) && animationSettled)
    }

    private var frameInterval: TimeInterval {
        switch lifecycle {
        case .idle, .offline:
            1.0 / 30.0
        default:
            1.0 / 60.0
        }
    }

    private func isFiniteLifecycle(_ lifecycle: AgentLifecycle) -> Bool {
        lifecycle == .starting || lifecycle == .succeeded || lifecycle == .interrupted
    }

    private func elapsed(
        at date: Date,
        startedAt: Date,
        lifecycle: AgentLifecycle
    ) -> TimeInterval {
        reduceMotion
            ? PixelMotionEngine.reducedMotionElapsed(lifecycle: lifecycle)
            : max(0, date.timeIntervalSince(startedAt))
    }

    private func renderedFrame(
        for key: PixelRenderKey,
        startedAt: Date,
        at date: Date,
        transition: PixelFrameTransition?
    ) -> PixelRenderedFrame {
        let targetElapsed = elapsed(at: date, startedAt: startedAt, lifecycle: key.lifecycle)
        let target = PixelRenderedFrame(
            samples: PixelMotionEngine.sample(
                lifecycle: key.lifecycle,
                activity: key.activity,
                elapsed: targetElapsed
            ),
            colorHex: PixelPalette.hex(
                lifecycle: key.lifecycle,
                activity: key.activity
            )
        )
        guard !reduceMotion, let transition else {
            return target
        }
        let progress = PixelMotionEngine.transitionProgress(
            elapsed: max(0, date.timeIntervalSince(transition.startedAt))
        )
        guard progress < 1 else {
            return target
        }
        return PixelRenderedFrame(
            samples: PixelMotionEngine.blendSamples(
                from: transition.source.samples,
                to: target.samples,
                progress: progress
            ),
            colorHex: PixelPalette.blend(
                from: transition.source.colorHex,
                to: target.colorHex,
                progress: progress
            )
        )
    }

    private func draw(
        in graphics: inout GraphicsContext,
        size: CGSize,
        frame: PixelRenderedFrame,
        elapsed: TimeInterval
    ) {
        let color = Color(pixelHex: frame.colorHex)
        let burst = PixelMotionEngine.burst(lifecycle: lifecycle, elapsed: elapsed)
        let side = min(size.width, size.height) * (compact ? 0.68 : 0.62)
        let step = side / 3
        let cell = step * 0.58
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        for sample in frame.samples {
            let row = Double(sample.index / 3 - 1)
            let column = Double(sample.index % 3 - 1)
            let point = CGPoint(
                x: center.x + (column + sample.offsetX) * step,
                y: center.y + (row + sample.offsetY) * step
            )
            let cellSide = cell * sample.scale
            let rect = CGRect(
                x: point.x - cellSide / 2,
                y: point.y - cellSide / 2,
                width: cellSide,
                height: cellSide
            )

            // 外、中、内三层 Bloom 跟随单格像素位移与缩放。
            for glow in PixelMotionEngine.glowLayers(
                intensity: sample.intensity,
                burst: burst
            ).reversed() where glow.opacity > 0.005 {
                graphics.drawLayer { layer in
                    layer.addFilter(.blur(radius: glow.blurRadius))
                    layer.fill(
                        Path(rect),
                        with: .color(color.opacity(min(1, glow.opacity)))
                    )
                }
            }

            graphics.fill(Path(rect), with: .color(color.opacity(0.04)))
            graphics.fill(Path(rect), with: .color(color.opacity(0.03 + sample.intensity * 0.97)))
        }
    }
}
