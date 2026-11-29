import XCTest
@testable import AgentPager

final class ArcadeSoundsTests: XCTestCase {
    func testInitialSnapshotOnlyEstablishesBaseline() {
        let tracker = TaskSoundTracker()
        XCTAssertNil(tracker.nextCue(tasks: [makeTask("one", .running)]))
    }

    func testDetectsCompletionPerTask() {
        let tracker = TaskSoundTracker()
        _ = tracker.nextCue(tasks: [
            makeTask("running", .running),
            makeTask("done", .running),
        ])

        let cue = tracker.nextCue(tasks: [
            makeTask("running", .running, updatedAt: 20),
            makeTask("done", .succeeded, updatedAt: 30),
        ])
        XCTAssertEqual(cue, .taskComplete)
    }

    func testNewRunningTaskPlaysAcknowledge() {
        let tracker = TaskSoundTracker()
        _ = tracker.nextCue(tasks: [])
        let cue = tracker.nextCue(tasks: [makeTask("new", .running)])
        XCTAssertEqual(cue, .taskAcknowledge)
    }

    func testSimulatorTransitionsPlayMatchingCues() {
        let tracker = TaskSoundTracker()
        _ = tracker.nextCue(tasks: [])

        XCTAssertNil(tracker.nextCue(tasks: [makeTask("agentgrid-simulator", .starting)]))
        XCTAssertEqual(
            tracker.nextCue(tasks: [makeTask("agentgrid-simulator", .running, updatedAt: 20)]),
            .taskAcknowledge
        )
        XCTAssertEqual(
            tracker.nextCue(tasks: [makeTask("agentgrid-simulator", .waitingApproval, updatedAt: 30)]),
            .inputRequired
        )
        XCTAssertEqual(
            tracker.nextCue(tasks: [makeTask("agentgrid-simulator", .running, updatedAt: 40)]),
            .taskAcknowledge
        )
        XCTAssertEqual(
            tracker.nextCue(tasks: [makeTask("agentgrid-simulator", .succeeded, updatedAt: 50)]),
            .taskComplete
        )
        XCTAssertEqual(
            tracker.nextCue(tasks: [makeTask("agentgrid-simulator", .interrupted, updatedAt: 60)]),
            .taskInterrupted
        )
    }

    func testInputRequiredTakesPriorityOverComplete() {
        let tracker = TaskSoundTracker()
        _ = tracker.nextCue(tasks: [
            makeTask("approval", .running),
            makeTask("done", .running),
        ])

        let cue = tracker.nextCue(tasks: [
            makeTask("approval", .waitingApproval, updatedAt: 20),
            makeTask("done", .succeeded, updatedAt: 30),
        ])
        XCTAssertEqual(cue, .inputRequired)
    }

    func testContentUpdatesAndMutedTasksStaySilent() {
        let tracker = TaskSoundTracker()
        _ = tracker.nextCue(tasks: [makeTask("one", .running)])

        XCTAssertNil(tracker.nextCue(tasks: [makeTask("one", .running, updatedAt: 20)]))
        XCTAssertNil(tracker.nextCue(tasks: [makeTask("one", .succeeded, updatedAt: 30, isMuted: true)]))
    }

    func testDisabledMasterSwitchUpdatesBaselineWithoutReplay() {
        let tracker = TaskSoundTracker()
        _ = tracker.nextCue(tasks: [makeTask("one", .running)])

        XCTAssertNil(tracker.nextCue(tasks: [makeTask("one", .succeeded, updatedAt: 20)], soundEnabled: false))
        XCTAssertNil(tracker.nextCue(tasks: [makeTask("one", .succeeded, updatedAt: 20)], soundEnabled: true))
    }

    func testSynthesizerProducesStableNonSilentWaveforms() {
        let expectedLengths: [ArcadeSoundCue: Int] = [
            .taskAcknowledge: 3_520,
            .inputRequired: 9_600,
            .taskComplete: 17_600,
            .taskInterrupted: 8_000,
        ]

        for cue in ArcadeSoundCue.allCases {
            let first = ArcadeSoundSynthesizer.render(cue, sampleRate: 16_000)
            let second = ArcadeSoundSynthesizer.render(cue, sampleRate: 16_000)
            XCTAssertEqual(first.count, expectedLengths[cue])
            XCTAssertTrue(first.contains { $0 != 0 })
            XCTAssertEqual(first, second)
        }

        XCTAssertNotEqual(
            ArcadeSoundSynthesizer.render(.taskAcknowledge, sampleRate: 16_000),
            ArcadeSoundSynthesizer.render(.taskComplete, sampleRate: 16_000)
        )
    }

    func testTaskCompleteUsesSquareWaveDutyCycle() {
        let sampleRate = 16_000
        let samples = ArcadeSoundSynthesizer.render(.taskComplete, sampleRate: sampleRate)
        let steadyStart = Int(Double(sampleRate) * 0.01)
        let steadyEnd = Int(Double(sampleRate) * 0.06)
        let steady = samples[steadyStart..<steadyEnd]
        let positiveRatio = Double(steady.filter { $0 > 0 }.count) / Double(steady.count)
        XCTAssertTrue((0.42...0.58).contains(positiveRatio))
    }

    private func makeTask(
        _ id: String,
        _ lifecycle: AgentLifecycle,
        updatedAt: Int64 = 10,
        isMuted: Bool = false
    ) -> TaskSnapshot {
        TaskSnapshot(
            id: id,
            source: .codexDesktop,
            projectName: "AgentGrid",
            lifecycle: lifecycle,
            startedAt: 1,
            updatedAt: updatedAt,
            completedAt: lifecycle == .succeeded ? updatedAt : nil,
            isMuted: isMuted
        )
    }
}
