import CoreAudio
import Foundation

public struct AudioLevelSnapshot: Sendable {
    public let rmsAWeightedDBFS: Float
    public let peakUnweightedDBFS: Float
    public let rmsLinear: Float
    public let peakLinear: Float
    public let status: AudioCaptureStatus
    public let lastSampleMonotonicTime: Double?
    public let sampleRate: Double?
    public let formatDescription: String?
    public let frequencyCalibrationApplied: Bool
    public let calibrationFallbackReason: String?

    public init(
        rmsAWeightedDBFS: Float,
        peakUnweightedDBFS: Float,
        rmsLinear: Float,
        peakLinear: Float,
        status: AudioCaptureStatus,
        lastSampleMonotonicTime: Double?,
        sampleRate: Double?,
        formatDescription: String?,
        frequencyCalibrationApplied: Bool,
        calibrationFallbackReason: String?
    ) {
        self.rmsAWeightedDBFS = rmsAWeightedDBFS
        self.peakUnweightedDBFS = peakUnweightedDBFS
        self.rmsLinear = rmsLinear
        self.peakLinear = peakLinear
        self.status = status
        self.lastSampleMonotonicTime = lastSampleMonotonicTime
        self.sampleRate = sampleRate
        self.formatDescription = formatDescription
        self.frequencyCalibrationApplied = frequencyCalibrationApplied
        self.calibrationFallbackReason = calibrationFallbackReason
    }

    public var hasUsableAudio: Bool {
        status == .capturing && rmsAWeightedDBFS > -80
    }
}

public enum AudioCaptureStatus: Sendable, Equatable {
    case idle
    case starting
    case capturing
    case noPermission
    case noAudio
    case failed(String)
}

public enum AudioMonitorError: LocalizedError {
    case processTapUnsupported
    case permissionRequired(OSStatus)
    case audioUnavailable(OSStatus)
    case processTapCreationFailed(OSStatus)
    case aggregateCreationFailed(OSStatus)
    case unsupportedAudioFormat(String)
    case ioProcCreationFailed(OSStatus)
    case startFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .processTapUnsupported:
            "当前系统不支持 CoreAudio 系统音频 tap"
        case .permissionRequired:
            "系统音频权限未授权"
        case .audioUnavailable:
            "当前没有可读取的系统输出音频"
        case .processTapCreationFailed(let status):
            "系统音频 tap 创建失败 (\(Self.describe(status)))"
        case .aggregateCreationFailed(let status):
            "系统音频读取设备创建失败 (\(Self.describe(status)))"
        case .unsupportedAudioFormat(let description):
            "不支持的系统音频格式 (\(description))"
        case .ioProcCreationFailed(let status):
            "系统音频读取回调创建失败 (\(Self.describe(status)))"
        case .startFailed(let status):
            "系统音频读取启动失败 (\(Self.describe(status)))"
        }
    }

    private static func describe(_ status: OSStatus) -> String {
        let code = UInt32(bitPattern: status)
        let bytes = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }),
           let fourCC = String(bytes: bytes, encoding: .macOSRoman) {
            return "\(status) / \(fourCC)"
        }
        return "\(status)"
    }
}
