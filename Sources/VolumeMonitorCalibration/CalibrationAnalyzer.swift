import CoreAudio
import Foundation

public struct CalibrationInputDevice: Sendable, Equatable, Identifiable {
    public let id: AudioObjectID
    public let uid: String
    public let name: String
    public let transportType: UInt32

    public init(id: AudioObjectID, uid: String, name: String, transportType: UInt32) {
        self.id = id
        self.uid = uid
        self.name = name
        self.transportType = transportType
    }

    public var isExternal: Bool {
        transportType != kAudioDeviceTransportTypeBuiltIn
            && transportType != kAudioDeviceTransportTypeVirtual
    }

    public var isContinuityCamera: Bool {
        transportType == kAudioDeviceTransportTypeContinuityCaptureWired
            || transportType == kAudioDeviceTransportTypeContinuityCaptureWireless
    }
}

public enum CalibrationMicrophoneStatus: Sendable, Equatable {
    case idle
    case requestingPermission
    case running
    case noPermission
    case deviceChanged
    case failed(String)
}

public enum CalibrationMicrophoneStartTrigger: Sendable, Equatable {
    case windowPreparation
    case deviceSelection
    case manualDetectionButton

    public var startsCapture: Bool { self == .manualDetectionButton }
}

public enum CalibrationInputFormatValidator {
    public static let maximumSupportedChannelCount: UInt32 = 32

    public static func isValid(
        sampleRate: Double,
        channelCount: UInt32,
        isStandardPCM: Bool
    ) -> Bool {
        sampleRate.isFinite
            && sampleRate > 0
            && sampleRate <= 768_000
            && channelCount > 0
            && channelCount <= maximumSupportedChannelCount
            && isStandardPCM
    }
}

public struct CalibrationMicrophoneSnapshot: Sendable, Equatable {
    public let status: CalibrationMicrophoneStatus
    public let device: CalibrationInputDevice?
    public let rmsDBFS: Double
    public let peakDBFS: Double
    public let clipping: Bool
    public let noiseFloorDBFS: Double
    public let stabilityDB: Double
    public let inputChangeDB: Double
    public let tapDetected: Bool

    public init(
        status: CalibrationMicrophoneStatus,
        device: CalibrationInputDevice?,
        rmsDBFS: Double,
        peakDBFS: Double,
        clipping: Bool,
        noiseFloorDBFS: Double,
        stabilityDB: Double,
        inputChangeDB: Double,
        tapDetected: Bool
    ) {
        self.status = status
        self.device = device
        self.rmsDBFS = rmsDBFS
        self.peakDBFS = peakDBFS
        self.clipping = clipping
        self.noiseFloorDBFS = noiseFloorDBFS
        self.stabilityDB = stabilityDB
        self.inputChangeDB = inputChangeDB
        self.tapDetected = tapDetected
    }

    public var inputIsUsable: Bool {
        status == .running && rmsDBFS > -85 && !clipping
    }
}

public struct CalibrationFrequencyMeasurement: Sendable, Equatable {
    public let frequencyHz: Double
    public let levelDBFS: Double
    public let stabilityDB: Double
    public let peakDBFS: Double
    public let noiseFloorDBFS: Double
    public let snrDB: Double
    public let sampleCount: Int

    public init(
        frequencyHz: Double,
        levelDBFS: Double,
        stabilityDB: Double,
        peakDBFS: Double,
        noiseFloorDBFS: Double,
        snrDB: Double,
        sampleCount: Int
    ) {
        self.frequencyHz = frequencyHz
        self.levelDBFS = levelDBFS
        self.stabilityDB = stabilityDB
        self.peakDBFS = peakDBFS
        self.noiseFloorDBFS = noiseFloorDBFS
        self.snrDB = snrDB
        self.sampleCount = sampleCount
    }

    public var isClipping: Bool { peakDBFS > -3 }
}

public struct CalibrationBroadbandMeasurement: Sendable, Equatable {
    public let aWeightedDBFS: Double
    public let peakDBFS: Double
    public let durationSeconds: Double

    public init(aWeightedDBFS: Double, peakDBFS: Double, durationSeconds: Double) {
        self.aWeightedDBFS = aWeightedDBFS
        self.peakDBFS = peakDBFS
        self.durationSeconds = durationSeconds
    }

    public var isClipping: Bool { peakDBFS > -3 }
}

public struct CalibrationFrequencyWindowAnalysis: Sendable, Equatable {
    public let levelDBFS: Double
    public let stabilityDB: Double
    public let peakDBFS: Double
    public let sampleCount: Int
    public let windowLevelsDBFS: [Double]

    public init(
        levelDBFS: Double,
        stabilityDB: Double,
        peakDBFS: Double,
        sampleCount: Int,
        windowLevelsDBFS: [Double]
    ) {
        self.levelDBFS = levelDBFS
        self.stabilityDB = stabilityDB
        self.peakDBFS = peakDBFS
        self.sampleCount = sampleCount
        self.windowLevelsDBFS = windowLevelsDBFS
    }
}

public enum CalibrationFrequencyAnalyzer {
    public static let windowDurationSeconds = 1.0
    public static let windowCount = 3

    public static func analyze(
        samplesByChannel: [[Float]],
        sampleRate: Double,
        frequencyHz: Double,
        windowDuration: Double = windowDurationSeconds,
        windows: Int = windowCount
    ) -> CalibrationFrequencyWindowAnalysis? {
        guard sampleRate > 0, frequencyHz > 0, frequencyHz < sampleRate / 2,
              windowDuration >= 0.5, windows >= 2 else { return nil }
        let framesPerWindow = Int((sampleRate * windowDuration).rounded())
        let requiredFrames = framesPerWindow * windows
        guard framesPerWindow > 1 else { return nil }

        var strongest: CalibrationFrequencyWindowAnalysis?
        for channelSamples in samplesByChannel where channelSamples.count >= requiredFrames {
            let start = channelSamples.count - requiredFrames
            var levels: [Double] = []
            var peak = 0.0
            levels.reserveCapacity(windows)
            for windowIndex in 0..<windows {
                let lower = start + windowIndex * framesPerWindow
                let upper = lower + framesPerWindow
                let window = channelSamples[lower..<upper]
                levels.append(dbFS(goertzelRMS(
                    samples: window,
                    sampleRate: sampleRate,
                    frequencyHz: frequencyHz
                )))
                for sample in window { peak = max(peak, abs(Double(sample))) }
            }
            let result = CalibrationFrequencyWindowAnalysis(
                levelDBFS: energyMeanDB(levels),
                stabilityDB: standardDeviation(levels),
                peakDBFS: dbFS(peak),
                sampleCount: requiredFrames,
                windowLevelsDBFS: levels
            )
            if strongest == nil || result.levelDBFS > strongest!.levelDBFS {
                strongest = result
            }
        }
        return strongest
    }

    public static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
            / Double(values.count - 1)
        return sqrt(max(0, variance))
    }

    private static func energyMeanDB(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return -96 }
        let meanPower = values.reduce(0) { $0 + pow(10, $1 / 10) } / Double(values.count)
        return 10 * log10(max(meanPower, 1e-12))
    }

    private static func dbFS(_ linear: Double) -> Double {
        guard linear > 0.000_015_848_9 else { return -96 }
        return min(0, max(-96, 20 * log10(linear)))
    }

    private static func goertzelRMS(
        samples: ArraySlice<Float>,
        sampleRate: Double,
        frequencyHz: Double
    ) -> Double {
        let omega = 2 * Double.pi * frequencyHz / sampleRate
        let coefficient = 2 * cos(omega)
        var s1 = 0.0
        var s2 = 0.0
        var windowSum = 0.0
        let denominator = Double(max(1, samples.count - 1))
        for (offset, sample) in samples.enumerated() {
            let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(offset) / denominator)
            let current = Double(sample) * window + coefficient * s1 - s2
            s2 = s1
            s1 = current
            windowSum += window
        }
        let real = s1 - s2 * cos(omega)
        let imaginary = s2 * sin(omega)
        let peakAmplitude = windowSum > 0 ? 2 * hypot(real, imaginary) / windowSum : 0
        return peakAmplitude / sqrt(2)
    }
}
