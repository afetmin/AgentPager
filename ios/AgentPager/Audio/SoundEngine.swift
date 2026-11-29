import AVFoundation
import Foundation
import UIKit

final class SoundEngine: @unchecked Sendable {
    private static let enabledKey = "agentgrid.sound.enabled"

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "com.agentgrid.mobile.sound")
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var attached = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(ArcadeSoundSynthesizer.defaultSampleRate),
            channels: 1,
            interleaved: false
        )!
    }

    var isEnabled: Bool {
        if defaults.object(forKey: Self.enabledKey) == nil {
            return true
        }
        return defaults.bool(forKey: Self.enabledKey)
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKey)
    }

    func play(_ cue: ArcadeSoundCue) {
        guard isEnabled else { return }

        if cue == .inputRequired {
            Task { @MainActor in
                let generator = UINotificationFeedbackGenerator()
                generator.prepare()
                generator.notificationOccurred(.warning)
            }
        }

        queue.async { [weak self] in
            self?.playCueOnQueue(cue)
        }
    }

    func close() {
        queue.async { [weak self] in
            guard let self else { return }
            self.player.stop()
            if self.engine.isRunning {
                self.engine.stop()
            }
        }
    }

    private func playCueOnQueue(_ cue: ArcadeSoundCue) {
        let samples = ArcadeSoundSynthesizer.renderFloat(
            cue,
            sampleRate: Int(format.sampleRate)
        )
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let channelData = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                guard let baseAddress = source.baseAddress else { return }
                channelData.update(from: baseAddress, count: samples.count)
            }
        }

        do {
            let session = AVAudioSession.sharedInstance()
            // 终端是常亮前台界面，走 playback 通道，避免被静音开关吞掉。
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            if !attached {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                attached = true
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }

            player.stop()
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            player.play()
        } catch {
            // 模拟器无音频输出设备时静默忽略，不阻塞状态渲染。
        }
    }
}
