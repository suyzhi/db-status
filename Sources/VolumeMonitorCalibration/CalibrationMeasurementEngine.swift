import Foundation
import VolumeMonitorAudio
import VolumeMonitorCore

@MainActor
public final class CalibrationMeasurementEngine {
    public typealias ProgressHandler = @MainActor (CalibrationProgress) -> Void

    private let microphone: CalibrationMicrophoneMonitor
    private let toneGenerator: CalibrationToneGenerator
    private let outputMonitor: OutputDeviceMonitor
    public private(set) var isRunning = false

    public init(
        microphone: CalibrationMicrophoneMonitor,
        toneGenerator: CalibrationToneGenerator,
        outputMonitor: OutputDeviceMonitor
    ) {
        self.microphone = microphone
        self.toneGenerator = toneGenerator
        self.outputMonitor = outputMonitor
    }

    public func cancel() {
        toneGenerator.stop()
    }

    public func measureFrequencyResponse(
        outputDeviceUID: String,
        testSignalRMSDBFS: Double,
        maxSignalRMSDBFS: Double? = nil,
        allowSkipTopFrequencies: Bool = false,
        progress: @escaping ProgressHandler
    ) async throws -> FrequencySweepResult {
        let originalVolume = outputMonitor.snapshot().volumeScalar
        isRunning = true
        defer {
            toneGenerator.stop()
            if let originalVolume { _ = outputMonitor.setVolumeScalar(originalVolume) }
            isRunning = false
        }
        try await setOrAwaitVolume(0.5, outputDeviceUID: outputDeviceUID, progress: progress)

        var measurements: [(measurement: CalibrationFrequencyMeasurement, signalRMSDBFS: Double)] = []
        var skipped: [Double] = []
        var currentLevel = testSignalRMSDBFS
        for (index, frequency) in CalibrationProfile.requiredFrequenciesHz.enumerated() {
            try Task.checkCancellation()
            try verifyDevices(outputDeviceUID: outputDeviceUID)
            let fraction = Double(index) / Double(CalibrationProfile.requiredFrequenciesHz.count)
            do {
                let result = try await measureWithRetries(
                    frequencyHz: frequency,
                    initialRMSDBFS: currentLevel,
                    maxSignalRMSDBFS: maxSignalRMSDBFS,
                    outputDeviceUID: outputDeviceUID,
                    baseFraction: fraction,
                    progress: progress
                )
                currentLevel = min(currentLevel, result.usedSignalRMSDBFS)
                measurements.append((result.measurement, result.usedSignalRMSDBFS))
            } catch CalibrationMeasurementError.insufficientSNR
                where allowSkipTopFrequencies && frequency >= 8_000 {
                // 8/12 kHz 是开放式大耳最常出现的低频响点；A 加权暴露中该频段贡献很小，
                // 跳过并以最后一个有效点（≤8 kHz）截止是合理兜底。
                skipped.append(frequency)
                progress(CalibrationProgress(
                    message: "\(Int(frequency)) Hz 信噪比不足，已跳过（曲线将在该点上方截止）",
                    fraction: min(0.99, fraction + 0.04),
                    retry: 0
                ))
            }
        }
        if measurements.count < 7 {
            throw CalibrationMeasurementError.noMeasurement(1_000)
        }
        guard let reference = measurements.first(where: {
            abs($0.measurement.frequencyHz - 1_000) < 0.5
        }) else {
            throw CalibrationMeasurementError.noMeasurement(1_000)
        }
        let referenceNormalized = CalibrationMeasurementMath.normalizedAcousticLevel(
            microphoneLevelDBFS: reference.measurement.levelDBFS,
            signalRMSDBFS: reference.signalRMSDBFS
        )
        let points = measurements.map { item in
            FrequencyCalibrationPoint(
                frequencyHz: item.measurement.frequencyHz,
                relativeDB: CalibrationMeasurementMath.normalizedAcousticLevel(
                    microphoneLevelDBFS: item.measurement.levelDBFS,
                    signalRMSDBFS: item.signalRMSDBFS
                ) - referenceNormalized,
                stabilityDB: item.measurement.stabilityDB,
                measuredLevelDBFS: item.measurement.levelDBFS,
                signalRMSDBFS: item.signalRMSDBFS
            )
        }
        let summary = skipped.isEmpty
            ? "9 个频率点测量完成"
            : "\(points.count) 个频率点测量完成（已跳过：\(skipped.map { "\(Int($0)) Hz" }.joined(separator: "、"))；\(Int(points.map(\.frequencyHz).max() ?? 0)) Hz 以上按该点值延伸）"
        progress(CalibrationProgress(message: summary, fraction: 1, retry: 0))
        return FrequencySweepResult(
            points: points,
            minimumSNRDB: measurements.map(\.measurement.snrDB).min() ?? 0,
            testSignalRMSDBFS: currentLevel,
            skippedFrequencies: skipped
        )
    }

    public func measureVolumeCurve(
        outputDeviceUID: String,
        testSignalRMSDBFS: Double,
        maxSignalAtVolume: ((Float) -> Double?)? = nil,
        comfortableSignalAtVolume: ((Float) -> Double?)? = nil,
        progress: @escaping ProgressHandler
    ) async throws -> VolumeSweepResult {
        let originalVolume = outputMonitor.snapshot().volumeScalar
        isRunning = true
        defer {
            toneGenerator.stop()
            if let originalVolume { _ = outputMonitor.setVolumeScalar(originalVolume) }
            isRunning = false
        }

        var measurements: [(
            volume: Float,
            measurement: CalibrationFrequencyMeasurement,
            signalRMSDBFS: Double
        )] = []
        var currentLevel = testSignalRMSDBFS
        let volumes = CalibrationProfile.requiredVolumes
        for (index, volume) in volumes.enumerated() {
            try Task.checkCancellation()
            try verifyDevices(outputDeviceUID: outputDeviceUID)
            let fraction = Double(index) / Double(volumes.count)
            progress(CalibrationProgress(
                message: "正在设置系统音量到 \(Self.percentText(volume))",
                fraction: fraction,
                retry: 0
            ))
            try await setOrAwaitVolume(volume, outputDeviceUID: outputDeviceUID, progress: progress)
            // 高音量点先用较轻的测试音（约 80 dB），信噪比不够时再按封顶电平重测。
            let initialLevel = min(currentLevel, comfortableSignalAtVolume?(volume) ?? currentLevel)
            let result = try await measureWithRetries(
                frequencyHz: 1_000,
                initialRMSDBFS: initialLevel,
                maxSignalRMSDBFS: maxSignalAtVolume?(volume),
                outputDeviceUID: outputDeviceUID,
                baseFraction: fraction,
                progress: progress
            )
            currentLevel = min(currentLevel, result.usedSignalRMSDBFS)
            measurements.append((volume, result.measurement, result.usedSignalRMSDBFS))
        }

        // 原始读数一致性校验：系统音量升高，麦克风收到的电平不应出现 12 dB 以上下降。
        let sortedMeasurements = measurements.sorted { $0.volume < $1.volume }
        var previousMic: Double?
        for item in sortedMeasurements {
            let mic = item.measurement.levelDBFS
            if let previousMic, mic < previousMic - 12 {
                throw CalibrationMeasurementError.volumeCurveInconsistent(
                    volume: item.volume,
                    dropDB: previousMic - mic
                )
            }
            previousMic = mic
        }

        guard let reference = measurements.first(where: { abs($0.volume - 0.5) < 0.002 }) else {
            throw CalibrationMeasurementError.noMeasurement(1_000)
        }
        let referenceNormalized = CalibrationMeasurementMath.normalizedAcousticLevel(
            microphoneLevelDBFS: reference.measurement.levelDBFS,
            signalRMSDBFS: reference.signalRMSDBFS
        )
        let points = measurements.map { item in
            VolumeCalibrationPoint(
                systemVolume: item.volume,
                relativeDB: CalibrationMeasurementMath.normalizedAcousticLevel(
                    microphoneLevelDBFS: item.measurement.levelDBFS,
                    signalRMSDBFS: item.signalRMSDBFS
                ) - referenceNormalized,
                stabilityDB: item.measurement.stabilityDB,
                measuredLevelDBFS: item.measurement.levelDBFS,
                signalRMSDBFS: item.signalRMSDBFS
            )
        }
        progress(CalibrationProgress(
            message: "\(volumes.count) 个系统音量点测量完成",
            fraction: 1,
            retry: 0
        ))
        return VolumeSweepResult(
            points: points,
            minimumSNRDB: measurements.map(\.measurement.snrDB).min() ?? 0,
            referenceNormalizedLevelDBFS: referenceNormalized,
            testSignalRMSDBFS: currentLevel
        )
    }

    public func validateVolumeCurve(
        outputDeviceUID: String,
        volumeResult: VolumeSweepResult,
        progress: @escaping ProgressHandler
    ) async throws -> RelativeValidationResult {
        let validationVolume: Float = 0.6
        let originalVolume = outputMonitor.snapshot().volumeScalar
        isRunning = true
        defer {
            toneGenerator.stop()
            if let originalVolume { _ = outputMonitor.setVolumeScalar(originalVolume) }
            isRunning = false
        }
        try verifyDevices(outputDeviceUID: outputDeviceUID)
        try await setOrAwaitVolume(
            validationVolume,
            outputDeviceUID: outputDeviceUID,
            progress: progress
        )
        progress(CalibrationProgress(message: "正在 60% 音量进行独立验证", fraction: 0.2, retry: 0))
        let result = try await measureWithRetries(
            frequencyHz: 1_000,
            initialRMSDBFS: volumeResult.testSignalRMSDBFS,
            outputDeviceUID: outputDeviceUID,
            baseFraction: 0.3,
            progress: progress
        )
        guard let curve = VolumeCalibrationCurve(points: volumeResult.points) else {
            throw CalibrationStoreError.invalidProfile("音量曲线无法插值")
        }
        let predicted = curve.relativeDB(at: validationVolume) - curve.relativeDB(at: 0.5)
        let measured = CalibrationMeasurementMath.normalizedAcousticLevel(
            microphoneLevelDBFS: result.measurement.levelDBFS,
            signalRMSDBFS: result.usedSignalRMSDBFS
        )
            - volumeResult.referenceNormalizedLevelDBFS
        let error = abs(predicted - measured)
        progress(CalibrationProgress(
            message: Self.validationMessage(errorDB: error),
            fraction: 1,
            retry: 0
        ))
        return RelativeValidationResult(
            systemVolume: validationVolume,
            predictedRelativeDB: predicted,
            measuredRelativeDB: measured,
            absoluteErrorDB: error
        )
    }

    /// 手机对标：内置扬声器放粉红噪声，测 EM258 的 A 计权电平。用户同时读手机。
    /// 输入链（设备、采样率、增益）必须与戴耳机测量时一致，换算常数才成立。
    public func measureAcousticReference(
        noisePlayer: CalibrationNoisePlayer,
        progress: @escaping ProgressHandler
    ) async throws -> AcousticReferenceMeasurement {
        isRunning = true
        defer {
            noisePlayer.stop()
            isRunning = false
        }
        try verifyInputChain()
        progress(CalibrationProgress(message: "正在测量环境底噪（请保持安静）", fraction: 0.05, retry: 0))
        microphone.beginBroadbandMeasurement()
        try await waitWhileVerifyingInput(milliseconds: 2_500)
        guard let noise = microphone.finishBroadbandMeasurement() else {
            throw CalibrationMeasurementError.noMeasurement(0)
        }

        try noisePlayer.start()
        progress(CalibrationProgress(
            message: "正在播放粉红噪声：现在看手机读数，等它稳定后记下",
            fraction: 0.15,
            retry: 0
        ))
        try await waitWhileVerifyingInput(milliseconds: 2_000)
        var levels: [Double] = []
        var peak = -96.0
        for window in 0..<4 {
            microphone.beginBroadbandMeasurement()
            try await waitWhileVerifyingInput(milliseconds: 4_000)
            guard let measurement = microphone.finishBroadbandMeasurement() else {
                throw CalibrationMeasurementError.noMeasurement(0)
            }
            levels.append(measurement.aWeightedDBFS)
            peak = max(peak, measurement.peakDBFS)
            progress(CalibrationProgress(
                message: "正在播放粉红噪声：现在看手机读数，等它稳定后记下",
                fraction: 0.15 + 0.8 * Double(window + 1) / 4,
                retry: 0
            ))
        }
        noisePlayer.stop()

        let meanPower = levels.reduce(0) { $0 + pow(10, $1 / 10) } / Double(levels.count)
        let level = 10 * log10(meanPower)
        let stability = CalibrationFrequencyAnalyzer.standardDeviation(levels)
        let snr = level - noise.aWeightedDBFS
        if peak > -3 { throw CalibrationMeasurementError.clipping(0) }
        if snr < 15 { throw CalibrationMeasurementError.acousticReferenceSNR(snr) }
        if stability > 0.5 { throw CalibrationMeasurementError.unstable(frequency: 0, stability: stability) }
        progress(CalibrationProgress(message: "测量完成，请输入手机读数", fraction: 1, retry: 0))
        return AcousticReferenceMeasurement(
            microphoneAWeightedDBFS: level,
            stabilityDB: stability,
            noiseFloorDBFS: noise.aWeightedDBFS,
            snrDB: snr
        )
    }

    private func verifyInputChain() throws {
        guard microphone.verifySelectedDeviceIsPresent() else {
            throw CalibrationMeasurementError.inputDeviceChanged
        }
        guard microphone.matchesCurrentInputChain() else {
            throw CalibrationMeasurementError.inputChainChanged
        }
    }

    private func waitWhileVerifyingInput(milliseconds: Int) async throws {
        var remaining = milliseconds
        while remaining > 0 {
            try Task.checkCancellation()
            try verifyInputChain()
            let interval = min(500, remaining)
            try await Task.sleep(for: .milliseconds(interval))
            remaining -= interval
        }
    }

    public nonisolated static func percentText(_ volume: Float) -> String {
        let percent = Double(volume) * 100
        return percent == percent.rounded()
            ? "\(Int(percent))%"
            : String(format: "%.1f%%", percent)
    }

    private func measureWithRetries(
        frequencyHz: Double,
        initialRMSDBFS: Double,
        maxSignalRMSDBFS: Double? = nil,
        outputDeviceUID: String,
        baseFraction: Double,
        progress: @escaping ProgressHandler
    ) async throws -> (measurement: CalibrationFrequencyMeasurement, usedSignalRMSDBFS: Double) {
        var signalLevel = initialRMSDBFS
        var lastError: Error = CalibrationMeasurementError.noMeasurement(frequencyHz)
        let relativeCapDB = 12.0
        let requestedCap = maxSignalRMSDBFS ?? (initialRMSDBFS + relativeCapDB)
        let ceiling = max(initialRMSDBFS, min(requestedCap, -6.0))
        var jumpedToMax = false
        for attempt in 0...2 {
            try Task.checkCancellation()
            let label = attempt == 0 ? "" : "（自动提高到封顶电平重测 \(attempt)/2）"
            progress(CalibrationProgress(
                message: "测量 \(Int(frequencyHz)) Hz\(label)",
                fraction: min(0.99, baseFraction),
                retry: attempt
            ))

            microphone.beginFrequencyMeasurement(frequencyHz)
            try await waitWhileVerifyingDevices(
                milliseconds: 450,
                outputDeviceUID: outputDeviceUID
            )
            let noise = microphone.snapshot.noiseFloorDBFS
            _ = microphone.finishFrequencyMeasurement()

            let attemptSignalLevel = signalLevel
            let toneTask = Task { @MainActor in
                try await toneGenerator.playTone(
                    frequencyHz: frequencyHz,
                    duration: 4.6,
                    rmsDBFS: attemptSignalLevel
                )
            }
            defer { toneTask.cancel() }
            try await waitWhileVerifyingDevices(
                milliseconds: 800,
                outputDeviceUID: outputDeviceUID
            )
            microphone.beginFrequencyMeasurement(frequencyHz)
            try await waitWhileVerifyingDevices(
                milliseconds: 3_100,
                outputDeviceUID: outputDeviceUID
            )
            guard let measurement = microphone.finishFrequencyMeasurement(noiseFloorDBFS: noise) else {
                lastError = CalibrationMeasurementError.noMeasurement(frequencyHz)
                continue
            }
            _ = try? await toneTask.value

            if measurement.isClipping {
                lastError = CalibrationMeasurementError.clipping(frequencyHz)
                signalLevel -= 4
                continue
            }
            if measurement.snrDB < 12 {
                lastError = CalibrationMeasurementError.insufficientSNR(
                    frequency: frequencyHz,
                    snr: measurement.snrDB
                )
                if !jumpedToMax && ceiling > signalLevel {
                    signalLevel = ceiling
                    jumpedToMax = true
                    continue
                }
                continue
            }
            if measurement.stabilityDB > 0.5 {
                lastError = CalibrationMeasurementError.unstable(
                    frequency: frequencyHz,
                    stability: measurement.stabilityDB
                )
                continue
            }
            return (measurement, signalLevel)
        }
        throw lastError
    }

    private func verifyDevices(outputDeviceUID: String) throws {
        guard outputMonitor.snapshot().uid == outputDeviceUID else {
            throw CalibrationMeasurementError.outputDeviceChanged
        }
        guard microphone.verifySelectedDeviceIsPresent() else {
            throw CalibrationMeasurementError.inputDeviceChanged
        }
        guard microphone.matchesCurrentInputChain() else {
            throw CalibrationMeasurementError.inputChainChanged
        }
    }

    private func setOrAwaitVolume(
        _ target: Float,
        outputDeviceUID: String,
        progress: @escaping ProgressHandler
    ) async throws {
        if outputMonitor.setVolumeScalar(target) {
            for _ in 0..<15 {
                try verifyDevices(outputDeviceUID: outputDeviceUID)
                outputMonitor.refresh()
                try await Task.sleep(for: .milliseconds(100))
                if let volume = outputMonitor.snapshot().volumeScalar, abs(volume - target) < 0.015 {
                    return
                }
            }
        }

        progress(CalibrationProgress(
            message: "请把系统音量调到 \(Self.percentText(target))，检测到后会自动继续",
            fraction: 0,
            retry: 0
        ))
        for _ in 0..<600 {
            try Task.checkCancellation()
            try verifyDevices(outputDeviceUID: outputDeviceUID)
            outputMonitor.refresh()
            try await Task.sleep(for: .milliseconds(100))
            if let volume = outputMonitor.snapshot().volumeScalar, abs(volume - target) < 0.015 {
                return
            }
        }
        throw CalibrationMeasurementError.volumeUnavailable(target)
    }

    private func waitWhileVerifyingDevices(
        milliseconds: Int,
        outputDeviceUID: String
    ) async throws {
        var remaining = milliseconds
        var sinceLastVerify = Int.max
        while remaining > 0 {
            try Task.checkCancellation()
            // 设备枚举是 CoreAudio 全量查询，500 ms 一次即可，无需每 100 ms 一次。
            if sinceLastVerify >= 500 {
                try verifyDevices(outputDeviceUID: outputDeviceUID)
                sinceLastVerify = 0
            }
            let interval = min(100, remaining)
            try await Task.sleep(for: .milliseconds(interval))
            remaining -= interval
            sinceLastVerify += interval
        }
    }

    public static func validationMessage(errorDB: Double) -> String {
        if errorDB <= 1.0 { return "音量曲线验证通过" }
        if errorDB <= 2.0 { return "校准可用，但验证误差偏大" }
        return "校准验证失败，建议重新测试音量曲线"
    }
}
