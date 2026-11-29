import Foundation

public enum ArcadeSoundCue: CaseIterable, Equatable, Hashable, Sendable {
    case taskAcknowledge
    case inputRequired
    case taskComplete
    case taskInterrupted

    fileprivate var priority: Int {
        switch self {
        case .inputRequired: 400
        case .taskComplete: 300
        case .taskInterrupted: 200
        case .taskAcknowledge: 100
        }
    }
}

/// 只根据任务快照差分选择提示音，避免视图刷新或普通内容更新重复播放。
public final class TaskSoundTracker {
    private var initialized = false
    private var previousLifecycles: [String: AgentLifecycle] = [:]

    public init() {}

    public func nextCue(
        tasks: [TaskSnapshot],
        soundEnabled: Bool = true
    ) -> ArcadeSoundCue? {
        let currentLifecycles = Dictionary(
            tasks.map { ($0.id, $0.lifecycle) },
            uniquingKeysWith: { _, latest in latest }
        )
        if !initialized {
            initialized = true
            previousLifecycles = currentLifecycles
            return nil
        }

        let candidate: SoundCandidate?
        if soundEnabled {
            candidate = tasks
                .filter { !$0.isMuted }
                .filter { previousLifecycles[$0.id] != $0.lifecycle }
                .compactMap { task -> SoundCandidate? in
                    guard let cue = task.lifecycle.soundCue else { return nil }
                    return SoundCandidate(cue: cue, priority: cue.priority, updatedAt: task.updatedAt)
                }
                .max { lhs, rhs in
                    if lhs.priority != rhs.priority {
                        return lhs.priority < rhs.priority
                    }
                    return lhs.updatedAt < rhs.updatedAt
                }
        } else {
            candidate = nil
        }

        previousLifecycles = currentLifecycles
        return candidate?.cue
    }

    private struct SoundCandidate {
        let cue: ArcadeSoundCue
        let priority: Int
        let updatedAt: Int64
    }
}

/// 实时合成单声道 8-bit 提示音（方波、失谐声部、三角波与硬削波）。
public enum ArcadeSoundSynthesizer {
    public static let defaultSampleRate = 48_000

    public static func render(
        _ cue: ArcadeSoundCue,
        sampleRate: Int = defaultSampleRate
    ) -> [Int16] {
        let clipped = renderFloat(cue, sampleRate: sampleRate)
        return clipped.map { sample in
            Int16(sample * Float(Int16.max))
        }
    }

    public static func renderFloat(
        _ cue: ArcadeSoundCue,
        sampleRate: Int = defaultSampleRate
    ) -> [Float] {
        precondition(sampleRate >= 8_000, "采样率过低")
        let raw: [Float] = switch cue {
        case .taskAcknowledge: acknowledge(sampleRate: sampleRate)
        case .inputRequired: inputRequired(sampleRate: sampleRate)
        case .taskComplete: taskComplete(sampleRate: sampleRate)
        case .taskInterrupted: taskInterrupted(sampleRate: sampleRate)
        }
        return raw.map { min(1, max(-1, $0 * 1.5)) }
    }

    private static func acknowledge(sampleRate: Int) -> [Float] {
        var output = [Float](repeating: 0, count: sampleCount(seconds: 0.22, sampleRate: sampleRate))
        addPulse(
            into: &output,
            sampleRate: sampleRate,
            frequency: 987.76,
            startSeconds: 0.0,
            durationSeconds: 0.055,
            amplitude: 0.2,
            attackSeconds: 0.004,
            releaseSeconds: 0.008,
            dutyCycle: 0.5
        )
        addPulse(
            into: &output,
            sampleRate: sampleRate,
            frequency: 1_318.51,
            startSeconds: 0.06,
            durationSeconds: 0.12,
            amplitude: 0.24,
            attackSeconds: 0.008,
            releaseSeconds: 0.018,
            dutyCycle: 0.5
        )
        return output
    }

    private static func inputRequired(sampleRate: Int) -> [Float] {
        var output = [Float](repeating: 0, count: sampleCount(seconds: 0.6, sampleRate: sampleRate))
        addPulse(into: &output, sampleRate: sampleRate, frequency: 523.25, startSeconds: 0.0, durationSeconds: 0.1, amplitude: 0.2, attackSeconds: 0.005, releaseSeconds: 0.02, dutyCycle: 0.5)
        addPulse(into: &output, sampleRate: sampleRate, frequency: 698.46, startSeconds: 0.1, durationSeconds: 0.1, amplitude: 0.22, attackSeconds: 0.005, releaseSeconds: 0.02, dutyCycle: 0.5)
        addPulse(into: &output, sampleRate: sampleRate, frequency: 698.46, startSeconds: 0.28, durationSeconds: 0.1, amplitude: 0.2, attackSeconds: 0.005, releaseSeconds: 0.02, dutyCycle: 0.5)
        addPulse(into: &output, sampleRate: sampleRate, frequency: 880.0, startSeconds: 0.38, durationSeconds: 0.16, amplitude: 0.21, attackSeconds: 0.005, releaseSeconds: 0.03, dutyCycle: 0.5)
        addTriangle(
            into: &output,
            sampleRate: sampleRate,
            frequency: 174.61,
            startSeconds: 0.0,
            durationSeconds: 0.5,
            amplitude: 0.05,
            attackSeconds: 0.005,
            releaseSeconds: 0.1
        )
        return output
    }

    private static func taskComplete(sampleRate: Int) -> [Float] {
        var output = [Float](repeating: 0, count: sampleCount(seconds: 1.1, sampleRate: sampleRate))
        addPulse(into: &output, sampleRate: sampleRate, frequency: 659.25, startSeconds: 0.0, durationSeconds: 0.07, amplitude: 0.2, attackSeconds: 0.005, releaseSeconds: 0.02, dutyCycle: 0.5)
        addPulse(into: &output, sampleRate: sampleRate, frequency: 783.99, startSeconds: 0.08, durationSeconds: 0.07, amplitude: 0.2, attackSeconds: 0.005, releaseSeconds: 0.02, dutyCycle: 0.5)
        addPulse(into: &output, sampleRate: sampleRate, frequency: 1_046.5, startSeconds: 0.16, durationSeconds: 0.55, amplitude: 0.22, attackSeconds: 0.005, releaseSeconds: 0.25, dutyCycle: 0.5)
        addTriangle(into: &output, sampleRate: sampleRate, frequency: 523.25, startSeconds: 0.16, durationSeconds: 0.55, amplitude: 0.1, attackSeconds: 0.005, releaseSeconds: 0.2)
        addTriangle(into: &output, sampleRate: sampleRate, frequency: 1_046.5, startSeconds: 0.5, durationSeconds: 0.5, amplitude: 0.04, attackSeconds: 0.005, releaseSeconds: 0.2)
        return output
    }

    private static func taskInterrupted(sampleRate: Int) -> [Float] {
        var output = [Float](repeating: 0, count: sampleCount(seconds: 0.5, sampleRate: sampleRate))
        let frequencies = [261.63, 220.0, 174.61]
        for (index, frequency) in frequencies.enumerated() {
            let startSeconds = Double(index) * 0.13
            addPulse(
                into: &output,
                sampleRate: sampleRate,
                frequency: frequency,
                startSeconds: startSeconds,
                durationSeconds: 0.12,
                amplitude: 0.2,
                attackSeconds: 0.005,
                releaseSeconds: 0.015,
                dutyCycle: 0.5
            )
            addPulse(
                into: &output,
                sampleRate: sampleRate,
                frequency: frequency * 1.015,
                startSeconds: startSeconds,
                durationSeconds: 0.12,
                amplitude: 0.12,
                attackSeconds: 0.005,
                releaseSeconds: 0.015,
                dutyCycle: 0.5
            )
        }
        addTriangle(into: &output, sampleRate: sampleRate, frequency: 87.305, startSeconds: 0.0, durationSeconds: 0.4, amplitude: 0.06, attackSeconds: 0.005, releaseSeconds: 0.1)
        return output
    }

    private static func addPulse(
        into output: inout [Float],
        sampleRate: Int,
        frequency: Double,
        startSeconds: Double,
        durationSeconds: Double,
        amplitude: Double,
        attackSeconds: Double,
        releaseSeconds: Double,
        dutyCycle: Double
    ) {
        addWave(
            into: &output,
            sampleRate: sampleRate,
            startSeconds: startSeconds,
            durationSeconds: durationSeconds,
            amplitude: amplitude,
            attackSeconds: attackSeconds,
            releaseSeconds: releaseSeconds
        ) { elapsed in
            let phase = (elapsed * frequency).truncatingRemainder(dividingBy: 1.0)
            return phase < dutyCycle ? 1.0 : -1.0
        }
    }

    private static func addTriangle(
        into output: inout [Float],
        sampleRate: Int,
        frequency: Double,
        startSeconds: Double,
        durationSeconds: Double,
        amplitude: Double,
        attackSeconds: Double,
        releaseSeconds: Double
    ) {
        addWave(
            into: &output,
            sampleRate: sampleRate,
            startSeconds: startSeconds,
            durationSeconds: durationSeconds,
            amplitude: amplitude,
            attackSeconds: attackSeconds,
            releaseSeconds: releaseSeconds
        ) { elapsed in
            let phase = (elapsed * frequency).truncatingRemainder(dividingBy: 1.0)
            return 2.0 * abs(2.0 * phase - 1.0) - 1.0
        }
    }

    private static func addWave(
        into output: inout [Float],
        sampleRate: Int,
        startSeconds: Double,
        durationSeconds: Double,
        amplitude: Double,
        attackSeconds: Double,
        releaseSeconds: Double,
        waveform: (Double) -> Double
    ) {
        let start = sampleCount(seconds: startSeconds, sampleRate: sampleRate)
        let duration = sampleCount(seconds: durationSeconds, sampleRate: sampleRate)
        for offset in 0..<duration {
            let index = start + offset
            guard index < output.count else { return }
            let elapsed = Double(offset) / Double(sampleRate)
            let attack: Double = attackSeconds <= 0
                ? 1.0
                : min(1.0, max(0.0, elapsed / attackSeconds))
            let remaining = Double(duration - offset) / Double(sampleRate)
            let release: Double = releaseSeconds <= 0
                ? 1.0
                : min(1.0, max(0.0, remaining / releaseSeconds))
            output[index] += Float(waveform(elapsed) * amplitude * min(attack, release))
        }
    }

    private static func sampleCount(seconds: Double, sampleRate: Int) -> Int {
        Int(seconds * Double(sampleRate))
    }
}

private extension AgentLifecycle {
    var soundCue: ArcadeSoundCue? {
        switch self {
        // 只在真正进入运行态时确认，避免 starting -> running 连响两次。
        case .running: .taskAcknowledge
        case .waitingApproval, .waitingAnswer: .inputRequired
        case .succeeded: .taskComplete
        case .interrupted: .taskInterrupted
        default: nil
        }
    }
}
