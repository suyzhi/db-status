import AudioToolbox
import AVFAudio
import CoreAudio
import Foundation
import VolumeMonitorAudio

public enum CalibrationNoiseError: LocalizedError {
    case speakerUnavailable
    case outputUnitUnavailable
    case deviceSelectionFailed(OSStatus)
    case bufferCreationFailed

    public var errorDescription: String? {
        switch self {
        case .speakerUnavailable: "找不到 MacBook 内置扬声器，无法进行手机对标"
        case .outputUnitUnavailable: "无法创建扬声器输出"
        case .deviceSelectionFailed(let status): "无法切换到内置扬声器输出 (\(status))"
        case .bufferCreationFailed: "无法创建粉红噪声缓冲区"
        }
    }
}

/// 手机对标用：直接从内置扬声器放粉红噪声，不改动系统默认输出设备。
@MainActor
public final class CalibrationNoisePlayer {
    public static let builtInSpeakerUID = "BuiltInSpeakerDevice"

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var restoreVolume: (deviceID: AudioObjectID, volume: Float)?

    public init() {}

    public var isPlaying: Bool { engine?.isRunning == true }

    public static func builtInSpeakerDeviceID() -> AudioObjectID? {
        CoreAudioPropertyReader.deviceID(forUID: builtInSpeakerUID)
    }

    /// 以固定数字电平循环播放粉红噪声，同时把扬声器音量设到 `deviceVolume`（结束后恢复）。
    public func start(rmsDBFS: Double = -20, deviceVolume: Float32 = 0.5) throws {
        stop()
        guard let deviceID = Self.builtInSpeakerDeviceID() else {
            throw CalibrationNoiseError.speakerUnavailable
        }
        let engine = AVAudioEngine()
        guard let outputUnit = engine.outputNode.audioUnit else {
            throw CalibrationNoiseError.outputUnitUnavailable
        }
        var selected = deviceID
        let status = AudioUnitSetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &selected,
            UInt32(MemoryLayout<AudioObjectID>.size)
        )
        guard status == noErr else { throw CalibrationNoiseError.deviceSelectionFailed(status) }

        let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw CalibrationNoiseError.outputUnitUnavailable
        }
        let frames = AVAudioFrameCount(sampleRate * 4)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let channels = buffer.floatChannelData else {
            throw CalibrationNoiseError.bufferCreationFailed
        }
        let samples = Self.makePinkNoise(frameCount: Int(frames), rmsDBFS: rmsDBFS)
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for channel in 0..<Int(format.channelCount) {
            channels[channel].update(from: samples, count: samples.count)
        }

        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        if let current = CoreAudioPropertyReader.readOutputVolume(deviceID: deviceID) {
            restoreVolume = (deviceID, current)
        }
        CoreAudioPropertyReader.setOutputVolume(deviceVolume, deviceID: deviceID, checkSettable: false)
        engine.prepare()
        try engine.start()
        player.scheduleBuffer(buffer, at: nil, options: [.loops])
        player.play()
        self.engine = engine
        self.player = player
    }

    public func stop() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        if let restoreVolume {
            CoreAudioPropertyReader.setOutputVolume(
                restoreVolume.volume,
                deviceID: restoreVolume.deviceID,
                checkSettable: false
            )
            self.restoreVolume = nil
        }
    }

    /// Paul Kellet 粉红滤波，按实际 RMS 归一化到目标电平。尾段交叉淡化进开头后丢弃，
    /// 循环播放时末尾样本与开头连续，没有接缝爆音。返回长度为 frameCount − 淡化长度。
    public nonisolated static func makePinkNoise(frameCount: Int, rmsDBFS: Double) -> [Float] {
        guard frameCount > 0 else { return [] }
        var generator = SystemRandomNumberGenerator()
        var b = [Double](repeating: 0, count: 7)
        var raw = [Double](repeating: 0, count: frameCount)
        for index in 0..<frameCount {
            let white = Double.random(in: -1...1, using: &generator)
            b[0] = 0.99886 * b[0] + white * 0.0555179
            b[1] = 0.99332 * b[1] + white * 0.0750759
            b[2] = 0.96900 * b[2] + white * 0.1538520
            b[3] = 0.86650 * b[3] + white * 0.3104856
            b[4] = 0.55000 * b[4] + white * 0.5329522
            b[5] = -0.7616 * b[5] - white * 0.0168980
            raw[index] = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + white * 0.5362
            b[6] = white * 0.115926
        }
        let fade = min(frameCount / 4, 2_048)
        for index in 0..<fade {
            let gain = Double(index) / Double(fade)
            let tail = frameCount - fade + index
            raw[index] = raw[index] * gain + raw[tail] * (1 - gain)
        }
        let used = raw[0..<(frameCount - fade)]
        let mean = used.reduce(0, +) / Double(used.count)
        let rms = sqrt(used.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(used.count))
        guard rms > 0 else { return [Float](repeating: 0, count: frameCount) }
        let scale = pow(10, rmsDBFS / 20) / rms
        return used.map { Float(($0 - mean) * scale) }
    }
}
