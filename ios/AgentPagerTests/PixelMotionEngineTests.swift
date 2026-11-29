import XCTest
@testable import AgentPager

final class PixelMotionEngineTests: XCTestCase {
    func testContinuousIntensityAndOffset() {
        let first = PixelMotionEngine.sample(lifecycle: .running, activity: .editing, elapsed: 0.100)
        let second = PixelMotionEngine.sample(lifecycle: .running, activity: .editing, elapsed: 0.116)

        XCTAssertEqual(first.count, 9)
        XCTAssertTrue(zip(first, second).contains { lhs, rhs in
            abs(lhs.intensity - rhs.intensity) > 0.0001
                || abs(lhs.offsetX - rhs.offsetX) > 0.0001
                || abs(lhs.offsetY - rhs.offsetY) > 0.0001
        })
        XCTAssertTrue(zip(first, second).allSatisfy { lhs, rhs in
            abs(lhs.intensity - rhs.intensity) < 0.30
                && abs(lhs.offsetX - rhs.offsetX) < 0.30
                && abs(lhs.offsetY - rhs.offsetY) < 0.30
        })
        XCTAssertTrue(first.allSatisfy { abs($0.offsetX) <= 1 && abs($0.offsetY) <= 1 })
    }

    func testThreeLayerBloomPerLitPixel() {
        let lit = PixelMotionEngine.glowLayers(intensity: 0.82, burst: 1.0)
        let dark = PixelMotionEngine.glowLayers(intensity: 0.0, burst: 1.0)

        XCTAssertEqual(lit.count, 3)
        XCTAssertTrue(lit.allSatisfy { $0.opacity > 0 && $0.blurRadius > 0 })
        XCTAssertGreaterThan(lit[0].opacity, lit[1].opacity)
        XCTAssertGreaterThan(lit[1].opacity, lit[2].opacity)
        XCTAssertGreaterThan(lit[0].opacity, 0.60)
        XCTAssertGreaterThan(lit[2].opacity, 0.15)
        XCTAssertGreaterThanOrEqual(lit[2].blurRadius, 18.0)
        XCTAssertTrue(dark.allSatisfy { $0.opacity == 0 })
    }

    func testFrameRateSchedulingStopsTerminalIdle() {
        XCTAssertEqual(PixelMotionEngine.targetFps(lifecycle: .running, elapsed: 2.0, motionEnabled: true), 60)
        XCTAssertEqual(PixelMotionEngine.targetFps(lifecycle: .idle, elapsed: 2.0, motionEnabled: true), 30)
        XCTAssertEqual(PixelMotionEngine.targetFps(lifecycle: .succeeded, elapsed: 1.2, motionEnabled: true), 0)
        XCTAssertEqual(PixelMotionEngine.targetFps(lifecycle: .running, elapsed: 0.2, motionEnabled: false), 0)
    }

    func testFrameSchedulingToleratesVsyncJitterWithoutBreaking30FpsThrottle() {
        let firstFrame: UInt64 = 10_000_000_000
        let nextVsync = firstFrame + 16_650_000

        XCTAssertTrue(PixelMotionEngine.shouldRenderFrame(lastFrameNanos: firstFrame, frameTimeNanos: nextVsync, fps: 60))
        XCTAssertFalse(PixelMotionEngine.shouldRenderFrame(lastFrameNanos: firstFrame, frameTimeNanos: nextVsync, fps: 30))
    }

    func testRecognizablePatternsAtSettledFrame() {
        let cases: [(AgentLifecycle, AgentActivity?)] = [
            (.offline, nil),
            (.idle, nil),
            (.starting, nil),
            (.running, .editing),
            (.interrupted, nil),
        ]

        for (lifecycle, activity) in cases {
            let samples = PixelMotionEngine.sample(lifecycle: lifecycle, activity: activity, elapsed: 1.6)
            let ranges = [
                range(of: samples.map(\.intensity)),
                range(of: samples.map(\.offsetX)),
                range(of: samples.map(\.offsetY)),
                range(of: samples.map(\.scale)),
            ]
            XCTAssertGreaterThanOrEqual(ranges.max() ?? 0, 0.08, "状态 \(lifecycle) 缺少可辨识图案")
        }
    }

    func testRenderStateRevisionTriggersRestart() {
        let previous = PixelRenderState(lifecycle: .interrupted, revision: 10, changedAtNanos: 100)
        var replay = previous
        replay.revision = 11
        replay.changedAtNanos = 200
        var unchanged = previous
        unchanged.changedAtNanos = 300

        XCTAssertTrue(replay.requiresMotionRestart(from: previous))
        XCTAssertFalse(unchanged.requiresMotionRestart(from: previous))
    }

    func testSucceededResolvesToCheckmark() {
        let samples = PixelMotionEngine.sample(lifecycle: .succeeded, activity: nil, elapsed: 1.2)
        let lit = Set(samples.filter { $0.intensity >= 0.80 }.map(\.index))
        let dark = Set(samples.filter { $0.intensity <= 0.10 }.map(\.index))

        XCTAssertEqual(lit, Set([2, 5, 6, 7]))
        XCTAssertEqual(dark, Set([0, 1, 3, 4, 8]))
    }

    func testWaitingAnswerAnimatesMiddleRowDots() {
        let samples = PixelMotionEngine.sample(lifecycle: .waitingAnswer, activity: nil, elapsed: 0.20)
        XCTAssertGreaterThan(samples[3].intensity, 0.90)
        XCTAssertGreaterThan(samples[3].intensity, samples[4].intensity)
        XCTAssertGreaterThanOrEqual(samples[4].intensity, samples[5].intensity)
        for index in [0, 1, 2, 6, 7, 8] {
            XCTAssertLessThan(samples[index].intensity, 0.18)
        }
    }

    func testRunningActivitiesHaveDistinctMotionSignatures() {
        let activities = AgentActivity.allCases
        let signatures = Dictionary(uniqueKeysWithValues: activities.map { activity in
            (activity, PixelMotionEngine.sample(lifecycle: .running, activity: activity, elapsed: 0.74))
        })

        for (index, lhs) in activities.enumerated() {
            for rhs in activities.dropFirst(index + 1) {
                let distance = zip(signatures[lhs]!, signatures[rhs]!).reduce(0.0) { total, pair in
                    total
                        + abs(pair.0.intensity - pair.1.intensity)
                        + abs(pair.0.offsetX - pair.1.offsetX)
                        + abs(pair.0.offsetY - pair.1.offsetY)
                        + abs(pair.0.scale - pair.1.scale)
                }
                XCTAssertGreaterThan(distance, 0.20, "活动 \(lhs) 与 \(rhs) 签名过于相似")
            }
        }
    }

    func testTransitionBlendsSamplesContinuously() {
        let from = PixelMotionEngine.sample(lifecycle: .idle, activity: nil, elapsed: 0.68)
        let to = PixelMotionEngine.sample(lifecycle: .waitingApproval, activity: nil, elapsed: 0.0)

        XCTAssertEqual(PixelMotionEngine.blendSamples(from: from, to: to, progress: 0), from)
        XCTAssertEqual(PixelMotionEngine.blendSamples(from: from, to: to, progress: 1), to)

        let midpoint = PixelMotionEngine.blendSamples(from: from, to: to, progress: 0.5)
        for index in midpoint.indices {
            XCTAssertEqual(midpoint[index].intensity, (from[index].intensity + to[index].intensity) / 2, accuracy: 0.0001)
        }
        XCTAssertGreaterThan(PixelMotionEngine.transitionProgress(elapsed: 0.08), 0.33)
        XCTAssertEqual(PixelMotionEngine.transitionProgress(elapsed: 0.24), 1.0, accuracy: 0.0001)
    }

    private func range(of values: [Double]) -> Double {
        (values.max() ?? 0) - (values.min() ?? 0)
    }
}
