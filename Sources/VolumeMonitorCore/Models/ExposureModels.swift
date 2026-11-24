import Foundation

public enum ExposureMode: String, Codable, Sendable, CaseIterable {
    case adult
    case conservative

    public var baselineDBA: Double { self == .adult ? 80 : 75 }
    public var displayName: String { self == .adult ? "WHO 成人模式" : "WHO 保守模式" }
}

public enum StatusBarDisplayMode: String, Codable, Sendable, CaseIterable {
    case estimatedDBA
    case sevenDayDose
    case rmsDBFS

    public var displayName: String {
        switch self {
        case .estimatedDBA: "估算 dBA"
        case .sevenDayDose: "过去 7 天暴露 %"
        case .rmsDBFS: "RMS(A) dBFS"
        }
    }
}

public struct ExposureBucket: Codable, Sendable, Equatable, Identifiable {
    public var id: Date { minute }
    public let minute: Date
    public var normalizedEnergyAt80Seconds: Double
    public var measuredDuration: Double
    public var peakDBA: Double
    public var deviceUID: String
    /// 按 App 分摊的能量（与 normalizedEnergyAt80Seconds 同单位）。缺失部分为未识别。
    public var appEnergy: [String: Double]? = nil
    /// 这一分钟有声时段内的系统音量范围（0~1）。用于事后核对"同音量读数不同"。
    public var volumeMin: Float? = nil
    public var volumeMax: Float? = nil
    /// 其中经 FFT 频响校准引擎算出的秒数；与 measuredDuration 相差大说明校准没生效。
    public var calibratedSeconds: Double? = nil

    public init(
        minute: Date,
        normalizedEnergyAt80Seconds: Double,
        measuredDuration: Double,
        peakDBA: Double,
        deviceUID: String,
        appEnergy: [String: Double]? = nil,
        volumeMin: Float? = nil,
        volumeMax: Float? = nil,
        calibratedSeconds: Double? = nil
    ) {
        self.minute = minute
        self.normalizedEnergyAt80Seconds = normalizedEnergyAt80Seconds
        self.measuredDuration = measuredDuration
        self.peakDBA = peakDBA
        self.deviceUID = deviceUID
        self.appEnergy = appEnergy
        self.volumeMin = volumeMin
        self.volumeMax = volumeMax
        self.calibratedSeconds = calibratedSeconds
    }

    /// 合并同一分钟的另一条记录：能量/时长相加、峰值取大、App 能量逐项相加。
    public mutating func absorb(_ other: ExposureBucket) {
        normalizedEnergyAt80Seconds += other.normalizedEnergyAt80Seconds
        measuredDuration += other.measuredDuration
        peakDBA = max(peakDBA, other.peakDBA)
        deviceUID = other.deviceUID
        volumeMin = [volumeMin, other.volumeMin].compactMap { $0 }.min()
        volumeMax = [volumeMax, other.volumeMax].compactMap { $0 }.max()
        if let seconds = other.calibratedSeconds {
            calibratedSeconds = (calibratedSeconds ?? 0) + seconds
        }
        if let otherApps = other.appEnergy {
            var merged = appEnergy ?? [:]
            for (key, value) in otherApps { merged[key, default: 0] += value }
            appEnergy = merged
        }
    }
}

/// 测量链路变更的标记（校准偏移、校准档案等）。历史数据不回溯修改，
/// 用标记说明哪天起数值口径变了。
public struct ExposureAnnotation: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let title: String
    public let detail: String

    public init(id: UUID = UUID(), date: Date = .now, title: String, detail: String) {
        self.id = id
        self.date = date
        self.title = title
        self.detail = detail
    }
}

public struct ExposureSummary: Sendable, Equatable {
    public let doseFraction: Double
    public let sessionLAeq: Double?
    public let sessionPeakDBA: Double?
    public let remainingTimeAtCurrentLevel: Double?

    public init(
        doseFraction: Double,
        sessionLAeq: Double?,
        sessionPeakDBA: Double?,
        remainingTimeAtCurrentLevel: Double?
    ) {
        self.doseFraction = doseFraction
        self.sessionLAeq = sessionLAeq
        self.sessionPeakDBA = sessionPeakDBA
        self.remainingTimeAtCurrentLevel = remainingTimeAtCurrentLevel
    }
}

public struct DailyExposureStat: Sendable, Equatable, Identifiable {
    public var id: Date { day }
    public let day: Date
    public let energy: Double
    public let seconds: Double

    public init(day: Date, energy: Double, seconds: Double) {
        self.day = day
        self.energy = energy
        self.seconds = seconds
    }

    public func dosePercent(mode: ExposureMode) -> Double {
        ExposureMath.doseFraction(normalizedEnergyAt80: energy, mode: mode) * 100
    }

    public var equivalentLevelDBA: Double? {
        ExposureMath.equivalentLevelDBA(normalizedEnergyAt80: energy, duration: seconds)
    }
}

public struct ExposureHistoryPoint: Sendable, Equatable, Identifiable {
    public var id: Date { minute }
    public let minute: Date
    public let equivalentLevelDBA: Double
    public let peakDBA: Double
    public let deviceUID: String

    public init(
        minute: Date,
        equivalentLevelDBA: Double,
        peakDBA: Double,
        deviceUID: String
    ) {
        self.minute = minute
        self.equivalentLevelDBA = equivalentLevelDBA
        self.peakDBA = peakDBA
        self.deviceUID = deviceUID
    }
}
