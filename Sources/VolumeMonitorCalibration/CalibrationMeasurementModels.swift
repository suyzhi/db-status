import Foundation
import VolumeMonitorCore

public enum CalibrationMeasurementMath {
    public static func normalizedAcousticLevel(
        microphoneLevelDBFS: Double,
        signalRMSDBFS: Double
    ) -> Double {
        microphoneLevelDBFS - signalRMSDBFS
    }

    public static func relativeDB(
        microphoneLevelDBFS: Double,
        signalRMSDBFS: Double,
        referenceMicrophoneLevelDBFS: Double,
        referenceSignalRMSDBFS: Double
    ) -> Double {
        normalizedAcousticLevel(
            microphoneLevelDBFS: microphoneLevelDBFS,
            signalRMSDBFS: signalRMSDBFS
        ) - normalizedAcousticLevel(
            microphoneLevelDBFS: referenceMicrophoneLevelDBFS,
            signalRMSDBFS: referenceSignalRMSDBFS
        )
    }
}

public struct CalibrationProgress: Sendable, Equatable {
    public let message: String
    public let fraction: Double
    public let retry: Int

    public init(message: String, fraction: Double, retry: Int) {
        self.message = message
        self.fraction = fraction
        self.retry = retry
    }
}

public struct FrequencySweepResult: Sendable, Equatable {
    public let points: [FrequencyCalibrationPoint]
    public let minimumSNRDB: Double
    public let testSignalRMSDBFS: Double
    public let skippedFrequencies: [Double]

    public init(
        points: [FrequencyCalibrationPoint],
        minimumSNRDB: Double,
        testSignalRMSDBFS: Double,
        skippedFrequencies: [Double] = []
    ) {
        self.points = points
        self.minimumSNRDB = minimumSNRDB
        self.testSignalRMSDBFS = testSignalRMSDBFS
        self.skippedFrequencies = skippedFrequencies
    }
}

public struct VolumeSweepResult: Sendable, Equatable {
    public let points: [VolumeCalibrationPoint]
    public let minimumSNRDB: Double
    public let referenceNormalizedLevelDBFS: Double
    public let testSignalRMSDBFS: Double

    public init(
        points: [VolumeCalibrationPoint],
        minimumSNRDB: Double,
        referenceNormalizedLevelDBFS: Double,
        testSignalRMSDBFS: Double
    ) {
        self.points = points
        self.minimumSNRDB = minimumSNRDB
        self.referenceNormalizedLevelDBFS = referenceNormalizedLevelDBFS
        self.testSignalRMSDBFS = testSignalRMSDBFS
    }
}

public struct AcousticReferenceMeasurement: Sendable, Equatable {
    public let microphoneAWeightedDBFS: Double
    public let stabilityDB: Double
    public let noiseFloorDBFS: Double
    public let snrDB: Double

    public init(
        microphoneAWeightedDBFS: Double,
        stabilityDB: Double,
        noiseFloorDBFS: Double,
        snrDB: Double
    ) {
        self.microphoneAWeightedDBFS = microphoneAWeightedDBFS
        self.stabilityDB = stabilityDB
        self.noiseFloorDBFS = noiseFloorDBFS
        self.snrDB = snrDB
    }
}

public struct RelativeValidationResult: Sendable, Equatable {
    public let systemVolume: Float
    public let predictedRelativeDB: Double
    public let measuredRelativeDB: Double
    public let absoluteErrorDB: Double

    public init(
        systemVolume: Float,
        predictedRelativeDB: Double,
        measuredRelativeDB: Double,
        absoluteErrorDB: Double
    ) {
        self.systemVolume = systemVolume
        self.predictedRelativeDB = predictedRelativeDB
        self.measuredRelativeDB = measuredRelativeDB
        self.absoluteErrorDB = absoluteErrorDB
    }
}

public enum CalibrationMeasurementError: LocalizedError {
    case outputDeviceChanged
    case inputDeviceChanged
    case inputChainChanged
    case volumeUnavailable(Float)
    case noMeasurement(Double)
    case clipping(Double)
    case insufficientSNR(frequency: Double, snr: Double)
    case unstable(frequency: Double, stability: Double)
    case volumeCurveInconsistent(volume: Float, dropDB: Double)
    case acousticReferenceSNR(Double)

    public var errorDescription: String? {
        switch self {
        case .outputDeviceChanged: "输出设备在校准过程中发生变化，测试已停止"
        case .inputDeviceChanged: "校准麦克风已断开或发生变化，测试已停止"
        case .inputChainChanged: "麦克风输入链在校准过程中发生变化，本次校准已停止，请重新开始。"
        case .volumeUnavailable(let volume): "请把系统音量调到 \(CalibrationMeasurementEngine.percentText(volume)) 后重试"
        case .noMeasurement(let frequency):
            frequency > 0 ? "\(Int(frequency)) Hz 没有获得足够的麦克风数据" : "没有获得足够的麦克风数据"
        case .clipping(let frequency):
            frequency > 0
                ? "\(Int(frequency)) Hz 测量时麦克风输入接近削波"
                : "麦克风输入接近削波：把 EM258 和手机离扬声器远一点后重测"
        case .acousticReferenceSNR(let snr):
            "粉红噪声比环境底噪只高 \(String(format: "%.1f", snr)) dB（需要 ≥15 dB）。请让 EM258 和手机离扬声器近一些（30 cm 左右），并保持环境安静后重测。"
        case .insufficientSNR(let frequency, let snr):
            "\(Int(frequency)) Hz 信噪比不足（\(String(format: "%.1f", snr)) dB）。已自动提高到封顶电平重试；仍不足时请重点检查：① 环境噪声——关闭风扇/空调/其它播放（开放式耳罩双向透声，噪声最容易混入低频测量）；② 探头位置——EM258 尽量贴近耳机单元中心并保持稳定（开放式大耳低频对探头位置敏感）；③ 保持耳机和探头不动后点击「仅重测当前阶段」"
        case .unstable(let frequency, let stability):
            frequency > 0
                ? "\(Int(frequency)) Hz 测量不稳定（\(String(format: "%.2f", stability)) dB）"
                : "粉红噪声测量不稳定（\(String(format: "%.2f", stability)) dB）：请保持手机、EM258 不动，周围安静后重测"
        case .volumeCurveInconsistent(let volume, let dropDB):
            "\(CalibrationMeasurementEngine.percentText(volume)) 音量点的麦克风读数比上一档低了约 \(String(format: "%.1f", dropDB)) dB，物理上不可能（该点可能没有真正以目标音量播放）。请确认：① 测试期间没有用键盘/遥控器/其它软件改动系统音量；② 耳机与 EM258 位置没有移动；③ 然后重测当前阶段。"
        }
    }
}
