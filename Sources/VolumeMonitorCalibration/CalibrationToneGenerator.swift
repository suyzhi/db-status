import AVFAudio
import Foundation

public enum CalibrationToneError: LocalizedError {
    case unsafeRequiredLevel
    case invalidOutputFormat
    case bufferCreationFailed

    public var errorDescription: String? {
        switch self {
        case .unsafeRequiredLevel: "当前耳机模型要求的安全测试电平过低，已停止测试"
        case .invalidOutputFormat: "当前输出设备不支持校准测试音格式"
        case .bufferCreationFailed: "无法创建校准测试音缓冲区"
        }
    }
}

@MainActor
public final class CalibrationToneGenerator {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    public private(set) var isPlaying = false

    public init() {
        engine.attach(player)
    }

    /// 校准测试音的声压安全上限（仅在校准过程中出现，单点几秒、总计一两分钟）。
    /// 90 dBA 对短时暴露是安全的；此前用 84 dBA 偏保守，开放式大耳高频/低频点
    /// 输出低，加上上限后常常够不到 15 dB 信噪比门槛。
    public nonisolated static let maximumCalibrationToneDBA: Double = 90
    /// 高音量点的首选测试音电平：信噪比够用，听起来也不刺耳。
    public nonisolated static let comfortableCalibrationToneDBA: Double = 80

    public nonisolated static func safeRMSDBFS(
        requested: Double = -25,
        estimatedFullScaleDBA: Float?
    ) throws -> Double {
        guard let estimatedFullScaleDBA, estimatedFullScaleDBA.isFinite else {
            return min(requested, -45)
        }
        let safe = min(requested, maximumCalibrationToneDBA - Double(estimatedFullScaleDBA))
        guard safe >= -70 else { throw CalibrationToneError.unsafeRequiredLevel }
        return safe
    }

    public func playTone(
        frequencyHz: Double,
        duration: TimeInterval,
        rmsDBFS: Double,
        fadeIn: TimeInterval = 0.3,
        fadeOut: TimeInterval = 0.2
    ) async throws {
        stop()
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CalibrationToneError.invalidOutputFormat
        }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        let frameCount = AVAudioFrameCount(max(1, (duration * format.sampleRate).rounded()))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channels = buffer.floatChannelData else {
            throw CalibrationToneError.bufferCreationFailed
        }
        buffer.frameLength = frameCount
        let totalFrames = Int(frameCount)
        let outputChannelCount = Int(format.channelCount)
        let outputSampleRate = format.sampleRate
        // 最长 4.6 秒的逐样本合成放到后台线程，避免在校准流程里阻塞主线程。
        let toneSamples = await Task.detached(priority: .userInitiated) {
            Self.makeToneSamples(
                frameCount: totalFrames,
                sampleRate: outputSampleRate,
                frequencyHz: frequencyHz,
                rmsDBFS: rmsDBFS,
                fadeIn: fadeIn,
                fadeOut: fadeOut
            )
        }.value
        for channel in 0..<outputChannelCount {
            channels[channel].update(from: toneSamples, count: totalFrames)
        }

        engine.prepare()
        try engine.start()
        let schedulingTask = Task { @MainActor [player] in
            await player.scheduleBuffer(buffer, at: nil, options: [])
        }
        await Task.yield()
        player.play()
        isPlaying = true
        defer {
            schedulingTask.cancel()
            stop()
        }
        try await Task.sleep(for: .seconds(duration))
        _ = await schedulingTask.result
    }

    nonisolated private static func makeToneSamples(
        frameCount: Int,
        sampleRate: Double,
        frequencyHz: Double,
        rmsDBFS: Double,
        fadeIn: TimeInterval,
        fadeOut: TimeInterval
    ) -> [Float] {
        guard frameCount > 0, sampleRate > 0 else { return [] }
        let peakAmplitude = pow(10, rmsDBFS / 20) * sqrt(2)
        let fadeInFrames = max(1, Int(fadeIn * sampleRate))
        let fadeOutFrames = max(1, Int(fadeOut * sampleRate))
        var samples = [Float](repeating: 0, count: frameCount)
        for frame in 0..<frameCount {
            let inGain = min(1, Double(frame) / Double(fadeInFrames))
            let framesRemaining = frameCount - 1 - frame
            let outGain = min(1, Double(framesRemaining) / Double(fadeOutFrames))
            let envelope = min(inGain, outGain)
            samples[frame] = Float(
                peakAmplitude * envelope *
                sin(2 * Double.pi * frequencyHz * Double(frame) / sampleRate)
            )
        }
        return samples
    }

    public func stop() {
        player.stop()
        engine.stop()
        engine.reset()
        isPlaying = false
    }
}
