import Foundation

public enum SensitivitySpec: Codable, Sendable, Equatable {
    case dbPerVolt(Float)
    case dbPerMilliwatt(value: Float, impedanceOhms: Float)

    public var dbPerVolt: Float? {
        switch self {
        case .dbPerVolt(let value):
            return value
        case .dbPerMilliwatt(let value, let impedanceOhms):
            guard impedanceOhms > 0 else { return nil }
            return value + 10 * log10(1_000 / impedanceOhms)
        }
    }
}

public enum TransducerKind: String, Codable, Sendable, CaseIterable {
    case wiredHeadphones
    case calibratedDevice

    public var displayName: String {
        switch self {
        case .wiredHeadphones: "有线耳机 / 电气模型"
        case .calibratedDevice: "蓝牙耳机或扬声器 / 声学校准"
        }
    }
}

public struct VolumeCurvePoint: Codable, Sendable, Equatable, Identifiable {
    public var id: Float { volumeScalar }
    public let volumeScalar: Float
    public let attenuationDB: Float

    public init(volumeScalar: Float, attenuationDB: Float) {
        self.volumeScalar = volumeScalar
        self.attenuationDB = attenuationDB
    }
}

public struct AcousticCalibrationPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: Float { volumeScalar }
    public let volumeScalar: Float
    public let fullScaleDBA: Float

    public init(volumeScalar: Float, fullScaleDBA: Float) {
        self.volumeScalar = volumeScalar
        self.fullScaleDBA = fullScaleDBA
    }
}

public struct OutputSourceProfile: Codable, Sendable, Equatable {
    public let maxOutputVRMS: Float
    public let volumeCurve: [VolumeCurvePoint]

    public init(maxOutputVRMS: Float, volumeCurve: [VolumeCurvePoint]) {
        self.maxOutputVRMS = maxOutputVRMS
        self.volumeCurve = volumeCurve
    }
}

public struct CalibrationRecord: Codable, Sendable, Equatable {
    public let offsetDB: Float
    public let date: Date
    public let reference: String

    public init(offsetDB: Float, date: Date, reference: String) {
        self.offsetDB = offsetDB
        self.date = date
        self.reference = reference
    }
}

public struct TransducerProfile: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var deviceUID: String
    public var kind: TransducerKind
    public var sensitivity: SensitivitySpec?
    /// 灵敏度规格对应的测量频率（Hz）。厂商常用 500 Hz 或 1 kHz；未填写按 1 kHz。
    public var sensitivityReferenceHz: Double?
    public var outputSource: OutputSourceProfile?
    public var acousticCalibrationPoints: [AcousticCalibrationPoint]
    public var calibration: CalibrationRecord?
    public var reference: String
    public var isConfirmed: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        deviceUID: String,
        kind: TransducerKind,
        sensitivity: SensitivitySpec? = nil,
        sensitivityReferenceHz: Double? = nil,
        outputSource: OutputSourceProfile? = nil,
        acousticCalibrationPoints: [AcousticCalibrationPoint] = [],
        calibration: CalibrationRecord? = nil,
        reference: String = "",
        isConfirmed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.deviceUID = deviceUID
        self.kind = kind
        self.sensitivity = sensitivity
        self.sensitivityReferenceHz = sensitivityReferenceHz
        self.outputSource = outputSource
        self.acousticCalibrationPoints = acousticCalibrationPoints
        self.calibration = calibration
        self.reference = reference
        self.isConfirmed = isConfirmed
    }
}

public enum EstimateConfidence: String, Codable, Sendable {
    case measuredAbsolute = "实测绝对校准"
    case calibrated = "已校准"
    case relativeCalibrated = "实测相对曲线"
    case specified = "规格估算"
    case estimatedCurve = "估算曲线"
}

public struct LevelEstimate: Sendable, Equatable {
    public let estimatedLevelDBA: Float
    public let confidence: EstimateConfidence
    public let profileName: String
    public let reference: String
    public let frequencyCalibrationApplied: Bool
    public let volumeCalibrationApplied: Bool
    public let absoluteLevelIsEstimated: Bool
    /// 频响校准存在但运行时未生效时，为避免低估而加上的保守补偿（dB）。
    public let frequencyFallbackCompensationDB: Float

    public init(
        estimatedLevelDBA: Float,
        confidence: EstimateConfidence,
        profileName: String,
        reference: String,
        frequencyCalibrationApplied: Bool,
        volumeCalibrationApplied: Bool,
        absoluteLevelIsEstimated: Bool,
        frequencyFallbackCompensationDB: Float
    ) {
        self.estimatedLevelDBA = estimatedLevelDBA
        self.confidence = confidence
        self.profileName = profileName
        self.reference = reference
        self.frequencyCalibrationApplied = frequencyCalibrationApplied
        self.volumeCalibrationApplied = volumeCalibrationApplied
        self.absoluteLevelIsEstimated = absoluteLevelIsEstimated
        self.frequencyFallbackCompensationDB = frequencyFallbackCompensationDB
    }
}

public struct OutputDeviceSnapshot: Sendable, Equatable {
    public let id: UInt32?
    public let uid: String?
    public let name: String?
    public let volumeScalar: Float?
    public let isMuted: Bool?

    public init(
        id: UInt32?,
        uid: String?,
        name: String?,
        volumeScalar: Float?,
        isMuted: Bool?
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.volumeScalar = volumeScalar
        self.isMuted = isMuted
    }

    public static let unavailable = OutputDeviceSnapshot(
        id: nil,
        uid: nil,
        name: nil,
        volumeScalar: nil,
        isMuted: nil
    )
}
