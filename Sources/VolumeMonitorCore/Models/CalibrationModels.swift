import Foundation

public enum AbsoluteCalibrationMode: String, Codable, Sendable, Equatable {
    case estimatedFromHeadphoneModel
    case acousticReference
}

public struct CalibrationInputChainFingerprint: Codable, Sendable, Equatable {
    public let deviceUID: String
    public let sampleRate: Double
    public let channelCount: Int
    public let formatDescription: String
    public let inputGainScalar: Float?

    public init(
        deviceUID: String,
        sampleRate: Double,
        channelCount: Int,
        formatDescription: String,
        inputGainScalar: Float?
    ) {
        self.deviceUID = deviceUID
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.formatDescription = formatDescription
        self.inputGainScalar = inputGainScalar
    }

    public func matchesCurrentInputChain(
        _ current: CalibrationInputChainFingerprint,
        gainTolerance: Float = 0.02
    ) -> Bool {
        guard deviceUID == current.deviceUID,
              abs(sampleRate - current.sampleRate) < 0.5,
              channelCount == current.channelCount,
              formatDescription == current.formatDescription else {
            return false
        }
        switch (inputGainScalar, current.inputGainScalar) {
        case (.none, .none):
            return true
        case let (.some(expected), .some(actual)):
            return abs(expected - actual) <= gainTolerance
        default:
            return false
        }
    }
}

public struct FrequencyCalibrationPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: Double { frequencyHz }
    public let frequencyHz: Double
    public let relativeDB: Double
    public let stabilityDB: Double
    public let measuredLevelDBFS: Double?
    /// 该频点实际播放的测试音电平（dBFS）。不同频点可能因削波回退/提高电平
    /// 而不同；保存它才能对 relativeDB 做审计（裸麦克风电平不能直接互比）。
    public let signalRMSDBFS: Double?

    public init(
        frequencyHz: Double,
        relativeDB: Double,
        stabilityDB: Double,
        measuredLevelDBFS: Double? = nil,
        signalRMSDBFS: Double? = nil
    ) {
        self.frequencyHz = frequencyHz
        self.relativeDB = relativeDB
        self.stabilityDB = stabilityDB
        self.measuredLevelDBFS = measuredLevelDBFS
        self.signalRMSDBFS = signalRMSDBFS
    }
}

public struct VolumeCalibrationPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: Float { systemVolume }
    public let systemVolume: Float
    public let relativeDB: Double
    public let stabilityDB: Double
    public let measuredLevelDBFS: Double?
    /// 该音量点实际播放的测试音电平（dBFS），用于审计与一致性校验。
    public let signalRMSDBFS: Double?

    public init(
        systemVolume: Float,
        relativeDB: Double,
        stabilityDB: Double,
        measuredLevelDBFS: Double? = nil,
        signalRMSDBFS: Double? = nil
    ) {
        self.systemVolume = systemVolume
        self.relativeDB = relativeDB
        self.stabilityDB = stabilityDB
        self.measuredLevelDBFS = measuredLevelDBFS
        self.signalRMSDBFS = signalRMSDBFS
    }
}

public struct MicrophoneResponsePoint: Codable, Sendable, Equatable, Identifiable {
    public var id: Double { frequencyHz }
    public let frequencyHz: Double
    /// Correction to add to the measured microphone level at this frequency.
    public let correctionDB: Double

    public init(frequencyHz: Double, correctionDB: Double) {
        self.frequencyHz = frequencyHz
        self.correctionDB = correctionDB
    }
}

public struct MicrophoneResponseProfile: Codable, Sendable, Equatable {
    public var name: String
    public var isIndividuallyCalibrated: Bool
    public var points: [MicrophoneResponsePoint]

    public init(
        name: String,
        isIndividuallyCalibrated: Bool,
        points: [MicrophoneResponsePoint]
    ) {
        self.name = name
        self.isIndividuallyCalibrated = isIndividuallyCalibrated
        self.points = points
    }

    public static let em258NominalUncorrected = MicrophoneResponseProfile(
        name: "EM258 标称频响（无个体校准文件）",
        isIndividuallyCalibrated: false,
        points: []
    )
}

/// 用手机/声级计给 EM258 定刻度后得到的绝对声压锚点。
public struct AcousticReferenceCalibration: Codable, Sendable, Equatable {
    /// 参考声级计（如 iPhone + NIOSH SLM）读数，dBA。
    public let referenceMeterDBA: Double
    /// 同一时刻 EM258 的 A 计权 RMS 电平，dBFS。
    public let microphoneAWeightedDBFS: Double
    public let microphoneStabilityDB: Double
    /// 参考设备说明，例如 "iPhone 15 Pro Max · NIOSH SLM"。
    public let referenceDescription: String
    public let measuredAt: Date
    /// 参考音量下，数字 RMS 0 dBFS 的 1 kHz 信号在耳道口产生的声压（dB SPL）。
    public let fullScaleRMSSPLAtReferenceVolume: Double

    public init(
        referenceMeterDBA: Double,
        microphoneAWeightedDBFS: Double,
        microphoneStabilityDB: Double,
        referenceDescription: String,
        measuredAt: Date,
        fullScaleRMSSPLAtReferenceVolume: Double
    ) {
        self.referenceMeterDBA = referenceMeterDBA
        self.microphoneAWeightedDBFS = microphoneAWeightedDBFS
        self.microphoneStabilityDB = microphoneStabilityDB
        self.referenceDescription = referenceDescription
        self.measuredAt = measuredAt
        self.fullScaleRMSSPLAtReferenceVolume = fullScaleRMSSPLAtReferenceVolume
    }

    /// EM258 dBFS → dB SPL 的换算常数。
    public var microphoneOffsetDB: Double { referenceMeterDBA - microphoneAWeightedDBFS }

    public var validationIssue: String? {
        let values = [
            referenceMeterDBA, microphoneAWeightedDBFS,
            microphoneStabilityDB, fullScaleRMSSPLAtReferenceVolume
        ]
        guard values.allSatisfy(\.isFinite) else { return "绝对校准包含无效数值" }
        guard (40...110).contains(referenceMeterDBA) else { return "参考声级计读数超出 40~110 dBA" }
        guard (60...140).contains(fullScaleRMSSPLAtReferenceVolume) else {
            return "实测满幅声压不在合理范围（60~140 dB）"
        }
        return nil
    }
}

public struct CalibrationQuality: Codable, Sendable, Equatable {
    public var averageStabilityDB: Double
    public var maximumStabilityDB: Double
    public var minimumSNRDB: Double
    public var relativeValidationErrorDB: Double?

    public init(
        averageStabilityDB: Double,
        maximumStabilityDB: Double,
        minimumSNRDB: Double,
        relativeValidationErrorDB: Double?
    ) {
        self.averageStabilityDB = averageStabilityDB
        self.maximumStabilityDB = maximumStabilityDB
        self.minimumSNRDB = minimumSNRDB
        self.relativeValidationErrorDB = relativeValidationErrorDB
    }

    public static let unmeasured = CalibrationQuality(
        averageStabilityDB: 0,
        maximumStabilityDB: 0,
        minimumSNRDB: 0,
        relativeValidationErrorDB: nil
    )

    public var grade: CalibrationQualityGrade {
        guard let validation = relativeValidationErrorDB else { return .poor }
        if minimumSNRDB >= 25, maximumStabilityDB <= 0.3, validation <= 1.0 {
            return .excellent
        }
        if minimumSNRDB >= 20, maximumStabilityDB <= 0.5, validation <= 1.5 {
            return .good
        }
        if minimumSNRDB >= 15, maximumStabilityDB <= 0.7, validation <= 2.0 {
            return .acceptable
        }
        return .poor
    }
}

public enum CalibrationQualityGrade: String, Codable, Sendable, Equatable, CaseIterable {
    case excellent
    case good
    case acceptable
    case poor

    public var displayName: String {
        switch self {
        case .excellent: "优秀"
        case .good: "良好"
        case .acceptable: "可用"
        case .poor: "较差"
        }
    }
}

public enum CalibrationValidationPolicy {
    public static func canSave(relativeValidationErrorDB: Double?) -> Bool {
        guard let error = relativeValidationErrorDB, error.isFinite else { return false }
        return error <= 2.0
    }
}

public struct CalibrationProfile: Codable, Sendable, Equatable, Identifiable {
    /// v2：音量曲线覆盖 25%~100%，可选手机对标的绝对校准。v1 档案仍可读取使用。
    public static let currentVersion = 2
    public static let supportedVersions = 1...2
    public static let requiredFrequenciesHz: [Double] = [63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 12_000]
    /// 全量程音量点，覆盖到 100% 才能不依赖估算曲线换算绝对值。
    public static let requiredVolumes: [Float] = [0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1.0]
    /// v1 只测 30/50/70%，50% 的绝对值仍依赖估算曲线。
    public static let legacyVolumes: [Float] = [0.3, 0.5, 0.7]

    public var version: Int
    public var id: UUID
    public var headphoneProfileID: UUID
    public var headphoneName: String
    public var outputDeviceUID: String
    public var outputDeviceName: String
    public var inputDeviceUID: String?
    public var inputDeviceName: String?
    public var inputChainFingerprint: CalibrationInputChainFingerprint?
    public var createdAt: Date
    public var referenceVolume: Float
    public var testSignalRMSDBFS: Double
    public var frequencyPoints: [FrequencyCalibrationPoint]
    public var volumePoints: [VolumeCalibrationPoint]
    public var frequencyCalibrationValid: Bool
    public var volumeCalibrationValid: Bool
    public var absoluteCalibrationMode: AbsoluteCalibrationMode
    public var microphoneResponse: MicrophoneResponseProfile
    public var quality: CalibrationQuality
    public var acousticReference: AcousticReferenceCalibration?

    public init(
        version: Int = CalibrationProfile.currentVersion,
        id: UUID = UUID(),
        headphoneProfileID: UUID,
        headphoneName: String,
        outputDeviceUID: String,
        outputDeviceName: String,
        inputDeviceUID: String? = nil,
        inputDeviceName: String? = nil,
        inputChainFingerprint: CalibrationInputChainFingerprint? = nil,
        createdAt: Date = .now,
        referenceVolume: Float = 0.5,
        testSignalRMSDBFS: Double = -35,
        frequencyPoints: [FrequencyCalibrationPoint] = [],
        volumePoints: [VolumeCalibrationPoint] = [],
        frequencyCalibrationValid: Bool = false,
        volumeCalibrationValid: Bool = false,
        absoluteCalibrationMode: AbsoluteCalibrationMode = .estimatedFromHeadphoneModel,
        microphoneResponse: MicrophoneResponseProfile = .em258NominalUncorrected,
        quality: CalibrationQuality = .unmeasured,
        acousticReference: AcousticReferenceCalibration? = nil
    ) {
        self.version = version
        self.id = id
        self.headphoneProfileID = headphoneProfileID
        self.headphoneName = headphoneName
        self.outputDeviceUID = outputDeviceUID
        self.outputDeviceName = outputDeviceName
        self.inputDeviceUID = inputDeviceUID
        self.inputDeviceName = inputDeviceName
        self.inputChainFingerprint = inputChainFingerprint
        self.createdAt = createdAt
        self.referenceVolume = referenceVolume
        self.testSignalRMSDBFS = testSignalRMSDBFS
        self.frequencyPoints = frequencyPoints
        self.volumePoints = volumePoints
        self.frequencyCalibrationValid = frequencyCalibrationValid
        self.volumeCalibrationValid = volumeCalibrationValid
        self.absoluteCalibrationMode = absoluteCalibrationMode
        self.microphoneResponse = microphoneResponse
        self.quality = quality
        self.acousticReference = acousticReference
    }
}
