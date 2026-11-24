import Combine
import Foundation
import VolumeMonitorAudio
import VolumeMonitorCalibration
import VolumeMonitorCore

enum CalibrationWizardStep: Int, CaseIterable {
    case microphone = 1
    case installation
    case frequency
    case volume
    case validation
    case absolute

    var title: String {
        switch self {
        case .microphone: "检测 EM258"
        case .installation: "固定耳机和麦克风"
        case .frequency: "自动频响测试"
        case .volume: "自动音量测试"
        case .validation: "验证"
        case .absolute: "手机对标"
        }
    }
}

@MainActor
final class CalibrationWizardViewModel: ObservableObject {
    @Published var step: CalibrationWizardStep = .microphone
    @Published var selectedInputUID = ""
    @Published var progressMessage = "正在查找音频输入设备…"
    @Published var progressFraction = 0.0
    @Published var errorMessage = ""
    @Published var isBusy = false
    @Published var frequencyResult: FrequencySweepResult?
    @Published var volumeResult: VolumeSweepResult?
    @Published var validationResult: RelativeValidationResult?
    @Published var acousticMeasurement: AcousticReferenceMeasurement?
    @Published var phoneReadingText = ""
    @Published var phoneDescription = "iPhone · NIOSH SLM"
    @Published var saved = false

    let microphone = CalibrationMicrophoneMonitor()
    private let toneGenerator = CalibrationToneGenerator()
    private let noisePlayer = CalibrationNoisePlayer()
    private let outputMonitor: OutputDeviceMonitor
    private let profiles: ProfileRepository
    private let calibrationStore: CalibrationStore
    private let dataStore: LocalDataStore
    private lazy var measurementEngine = CalibrationMeasurementEngine(
        microphone: microphone,
        toneGenerator: toneGenerator,
        outputMonitor: outputMonitor
    )
    private var activeTask: Task<Void, Never>?
    private var prepared = false

    var onSaved: (() -> Void)?

    init(
        outputMonitor: OutputDeviceMonitor,
        profiles: ProfileRepository,
        calibrationStore: CalibrationStore,
        dataStore: LocalDataStore = .shared
    ) {
        self.outputMonitor = outputMonitor
        self.profiles = profiles
        self.calibrationStore = calibrationStore
        self.dataStore = dataStore
    }

    var outputDevice: OutputDeviceSnapshot { outputMonitor.snapshot() }
    var headphoneProfile: TransducerProfile? { profiles.profile(for: outputDevice.uid) }
    var currentQuality: CalibrationQuality? {
        guard let frequencyResult, let volumeResult, let validationResult else { return nil }
        let stabilities = frequencyResult.points.map(\.stabilityDB)
            + volumeResult.points.map(\.stabilityDB)
        return CalibrationQuality(
            averageStabilityDB: stabilities.isEmpty ? 0 : stabilities.reduce(0, +) / Double(stabilities.count),
            maximumStabilityDB: stabilities.max() ?? 0,
            minimumSNRDB: min(frequencyResult.minimumSNRDB, volumeResult.minimumSNRDB),
            relativeValidationErrorDB: validationResult.absoluteErrorDB
        )
    }
    var canSaveCalibration: Bool {
        !saved && CalibrationValidationPolicy.canSave(
            relativeValidationErrorDB: validationResult?.absoluteErrorDB
        )
    }

    var speakerAvailable: Bool { CalibrationNoisePlayer.builtInSpeakerDeviceID() != nil }

    var phoneReadingDBA: Double? {
        let text = phoneReadingText.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "，", with: ".")
        guard let value = Double(text), (40...110).contains(value) else { return nil }
        return value
    }

    /// 手机对标得到的：参考音量下数字 RMS 0 dBFS 的 1 kHz 信号在耳道口的声压。
    var measuredFullScaleAtReference: Double? {
        guard let volumeResult, let acousticMeasurement, let phoneReadingDBA else { return nil }
        return volumeResult.referenceNormalizedLevelDBFS
            + (phoneReadingDBA - acousticMeasurement.microphoneAWeightedDBFS)
    }

    /// 同一点按耳机规格（灵敏度 × 最大输出）加实测音量曲线推算的值，用来交叉核对。
    var specFullScaleAtReference: Double? {
        guard let profile = headphoneProfile,
              let sensitivity = profile.sensitivity?.dbPerVolt,
              let source = profile.outputSource,
              let volumeResult,
              let fullVolume = volumeResult.points.first(where: { abs($0.systemVolume - 1) < 0.002 }),
              let spec100 = LevelEstimator.headphoneModelFullScaleDBA(
                  at: 1,
                  sensitivityDBV: sensitivity,
                  source: OutputSourceProfile(maxOutputVRMS: source.maxOutputVRMS, volumeCurve: [])
              ) else { return nil }
        let shift = frequencyResult.flatMap { result in
            FrequencyResponseInterpolator(points: result.points)?
                .responseDB(at: profile.sensitivityReferenceHz ?? 1_000)
        } ?? 0
        return Double(spec100) - shift - fullVolume.relativeDB
    }

    var prerequisiteIssue: String? {
        guard outputDevice.uid != nil else { return "无法读取当前输出设备 UID" }
        guard let profile = headphoneProfile, profile.isConfirmed else {
            return "请先在“设置与档案”中保存当前耳机的可信参数档案"
        }
        guard profile.kind == .wiredHeadphones,
              profile.sensitivity?.dbPerVolt != nil,
              profile.outputSource != nil else {
            return "EM258 相对校准当前需要有灵敏度和最大输出 Vrms 的有线耳机档案"
        }
        return nil
    }

    func prepare() {
        guard !prepared else { return }
        prepared = true
        microphone.refreshDevices()
        guard let device = microphone.preferredDevice() else {
            progressMessage = "没有找到可用的音频输入设备"
            return
        }
        selectedInputUID = device.uid
        handleInput(device, trigger: .windowPreparation)
        if let prerequisiteIssue {
            progressMessage = prerequisiteIssue
        }
    }

    func prepareForPresentation() {
        if case .idle = microphone.snapshot.status {
            prepared = false
            if saved {
                step = .microphone
                frequencyResult = nil
                volumeResult = nil
                validationResult = nil
                acousticMeasurement = nil
                phoneReadingText = ""
                saved = false
            }
            prepare()
        }
    }

    func selectInput(uid: String) {
        selectedInputUID = uid
        guard let device = microphone.devices.first(where: { $0.uid == uid }) else { return }
        handleInput(device, trigger: .deviceSelection)
    }

    func beginMicrophoneDetection() {
        errorMessage = ""
        guard prerequisiteIssue == nil else {
            progressMessage = prerequisiteIssue ?? "校准条件不满足"
            return
        }
        guard let device = microphone.devices.first(where: { $0.uid == selectedInputUID }) else {
            errorMessage = "请选择可用的输入设备"
            return
        }
        handleInput(device, trigger: .manualDetectionButton)
    }

    func goToInstallation() {
        errorMessage = ""
        step = .installation
    }

    func beginFrequencyTest() {
        guard let profile = headphoneProfile,
              let uid = outputDevice.uid,
              let sensitivity = profile.sensitivity?.dbPerVolt,
              let source = profile.outputSource else { return }
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            isBusy = true
            errorMessage = ""
            defer { isBusy = false }
            do {
                let fullScale = LevelEstimator.headphoneModelFullScaleDBA(
                    at: 0.5,
                    sensitivityDBV: sensitivity,
                    source: source
                )
                let safeLevel = try CalibrationToneGenerator.safeRMSDBFS(
                    estimatedFullScaleDBA: fullScale
                )
                // 安全封顶：即使自动提高电平，也不让预测声压越过 90 dBA 上限。
                let maxSignal = fullScale.map {
                    CalibrationToneGenerator.maximumCalibrationToneDBA - Double($0)
                }
                frequencyResult = try await measurementEngine.measureFrequencyResponse(
                    outputDeviceUID: uid,
                    testSignalRMSDBFS: safeLevel,
                    maxSignalRMSDBFS: maxSignal,
                    allowSkipTopFrequencies: true,
                    progress: updateProgress
                )
                step = .volume
            } catch is CancellationError {
                progressMessage = "测试已取消"
            } catch {
                handleMeasurementError(error)
            }
        }
    }

    func beginVolumeTest() {
        guard let uid = outputDevice.uid,
              let frequencyResult,
              let sensitivity = headphoneProfile?.sensitivity?.dbPerVolt,
              let source = headphoneProfile?.outputSource else { return }
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            isBusy = true
            errorMessage = ""
            defer { isBusy = false }
            do {
                let modelFullScale: (Float) -> Float? = { volume in
                    LevelEstimator.headphoneModelFullScaleDBA(
                        at: volume,
                        sensitivityDBV: sensitivity,
                        source: source
                    )
                }
                volumeResult = try await measurementEngine.measureVolumeCurve(
                    outputDeviceUID: uid,
                    testSignalRMSDBFS: frequencyResult.testSignalRMSDBFS,
                    maxSignalAtVolume: { volume in
                        modelFullScale(volume).map {
                            CalibrationToneGenerator.maximumCalibrationToneDBA - Double($0)
                        }
                    },
                    comfortableSignalAtVolume: { volume in
                        modelFullScale(volume).map {
                            CalibrationToneGenerator.comfortableCalibrationToneDBA - Double($0)
                        }
                    },
                    progress: updateProgress
                )
                step = .validation
                try await runValidation()
            } catch is CancellationError {
                progressMessage = "测试已取消"
            } catch {
                handleMeasurementError(error)
            }
        }
    }

    func retryCurrentStep() {
        errorMessage = ""
        if step == .frequency { beginFrequencyTest() }
        if step == .volume || step == .validation { beginVolumeTest() }
        if step == .absolute { beginAcousticReference() }
    }

    func goToAbsoluteStep() {
        errorMessage = ""
        step = .absolute
    }

    func beginAcousticReference() {
        activeTask?.cancel()
        acousticMeasurement = nil
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            isBusy = true
            errorMessage = ""
            defer { isBusy = false }
            do {
                acousticMeasurement = try await measurementEngine.measureAcousticReference(
                    noisePlayer: noisePlayer,
                    progress: updateProgress
                )
            } catch is CancellationError {
                progressMessage = "测试已取消"
            } catch {
                handleMeasurementError(error)
            }
        }
    }

    func retryVolumeCurve() {
        errorMessage = ""
        volumeResult = nil
        validationResult = nil
        saved = false
        beginVolumeTest()
    }

    func saveCalibration(useAcousticReference: Bool = false) {
        guard canSaveCalibration else {
            errorMessage = "校准验证误差超过 2 dB，不能保存；请重新测试音量曲线。"
            return
        }
        guard microphone.matchesCurrentInputChain() else {
            handleMeasurementError(CalibrationMeasurementError.inputChainChanged)
            return
        }
        guard let profile = headphoneProfile,
              let outputUID = outputDevice.uid,
              let frequencyResult,
              let volumeResult,
              let input = microphone.snapshot.device,
              let inputChainFingerprint = microphone.inputChainFingerprint,
              let quality = currentQuality else { return }
        var acousticReference: AcousticReferenceCalibration?
        if useAcousticReference {
            guard let acousticMeasurement,
                  let phoneReadingDBA,
                  let fullScale = measuredFullScaleAtReference else {
                errorMessage = "请先完成粉红噪声测量，并输入 40~110 之间的手机读数"
                return
            }
            acousticReference = AcousticReferenceCalibration(
                referenceMeterDBA: phoneReadingDBA,
                microphoneAWeightedDBFS: acousticMeasurement.microphoneAWeightedDBFS,
                microphoneStabilityDB: acousticMeasurement.stabilityDB,
                referenceDescription: phoneDescription.trimmingCharacters(in: .whitespaces),
                measuredAt: .now,
                fullScaleRMSSPLAtReferenceVolume: fullScale
            )
        }
        let calibration = CalibrationProfile(
            headphoneProfileID: profile.id,
            headphoneName: profile.name,
            outputDeviceUID: outputUID,
            outputDeviceName: outputDevice.name ?? outputUID,
            inputDeviceUID: input.uid,
            inputDeviceName: input.name,
            inputChainFingerprint: inputChainFingerprint,
            referenceVolume: 0.5,
            testSignalRMSDBFS: volumeResult.testSignalRMSDBFS,
            frequencyPoints: frequencyResult.points,
            volumePoints: volumeResult.points,
            frequencyCalibrationValid: true,
            volumeCalibrationValid: true,
            absoluteCalibrationMode: acousticReference == nil ? .estimatedFromHeadphoneModel : .acousticReference,
            microphoneResponse: .em258NominalUncorrected,
            quality: quality,
            acousticReference: acousticReference
        )
        do {
            try calibrationStore.save(calibration)
            let absolute = acousticReference.map {
                String(format: "绝对值：手机对标实测（%@，50%% 音量满幅 %.1f dB）",
                       $0.referenceDescription, $0.fullScaleRMSSPLAtReferenceVolume)
            } ?? "绝对值：按耳机规格换算"
            try? dataStore.addAnnotation(ExposureAnnotation(
                title: "保存 EM258 校准",
                detail: "\(profile.name) · 音量曲线 \(volumeResult.points.count) 点 · \(absolute)"
            ))
            saved = true
            progressMessage = "校准已保存；现在可以拔掉 EM258"
            microphone.stop()
            toneGenerator.stop()
            onSaved?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        measurementEngine.cancel()
        toneGenerator.stop()
        noisePlayer.stop()
        microphone.stop()
    }

    private func handleInput(
        _ device: CalibrationInputDevice,
        trigger: CalibrationMicrophoneStartTrigger
    ) {
        activeTask?.cancel()
        microphone.select(device: device)
        errorMessage = ""
        guard trigger.startsCapture else {
            progressMessage = "已选择 \(device.name)；点击“开始检测麦克风”后才会使用麦克风"
            return
        }
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            progressMessage = "正在请求麦克风权限并连接 \(device.name)…"
            await microphone.start(device: device)
            switch microphone.snapshot.status {
            case .running:
                progressMessage = "轻触 EM258，确认下方电平明显变化"
            case .noPermission:
                progressMessage = "麦克风权限未授权；系统音频权限不受影响"
            case .failed(let message):
                errorMessage = message
            default:
                break
            }
        }
    }

    private func runValidation() async throws {
        guard let uid = outputDevice.uid, let volumeResult else { return }
        validationResult = try await measurementEngine.validateVolumeCurve(
            outputDeviceUID: uid,
            volumeResult: volumeResult,
            progress: updateProgress
        )
    }

    private func updateProgress(_ progress: CalibrationProgress) {
        progressMessage = progress.message
        progressFraction = progress.fraction
    }

    private func handleMeasurementError(_ error: Error) {
        errorMessage = error.localizedDescription
        guard let measurementError = error as? CalibrationMeasurementError else { return }
        switch measurementError {
        case .inputChainChanged, .inputDeviceChanged, .outputDeviceChanged:
            frequencyResult = nil
            volumeResult = nil
            validationResult = nil
            microphone.stop()
        default:
            break
        }
    }
}
