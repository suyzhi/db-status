import AVFoundation
import Combine
import CoreAudio
import Foundation
import VolumeMonitorAudio
import VolumeMonitorCore

private final class MicrophoneCaptureState: @unchecked Sendable {
    /// 状态与宽带电平：主线程 10 Hz 读取，实时线程写入，持锁时间极短。
    let stateLock = NSLock()
    var status: CalibrationMicrophoneStatus = .idle
    var recentBroadbandLevels: [Double] = []
    var recentPeaks: [Double] = []
    var tapWasDetected = false

    /// 频点原始样本：只在实时线程与测量线程之间交换。独立于 stateLock，
    /// 避免主线程刷新界面时被大量样本写入 / 裁剪阻塞。
    let sampleLock = NSLock()
    var targetFrequencyHz: Double?
    var targetSamplesByChannel: [[Float]] = []
    var targetSampleRate = 0.0
}

@MainActor
public final class CalibrationMicrophoneMonitor: ObservableObject {
    @Published public private(set) var devices: [CalibrationInputDevice] = []
    @Published public private(set) var snapshot = CalibrationMicrophoneSnapshot(
        status: .idle,
        device: nil,
        rmsDBFS: -96,
        peakDBFS: -96,
        clipping: false,
        noiseFloorDBFS: -96,
        stabilityDB: 0,
        inputChangeDB: 0,
        tapDetected: false
    )

    private var engine: AVAudioEngine?
    private nonisolated let captureState = MicrophoneCaptureState()
    private var selectedDevice: CalibrationInputDevice?
    private var updateTimer: Timer?
    private var tapInstalled = false
    private var captureAttemptID: UUID?
    public private(set) var inputChainFingerprint: CalibrationInputChainFingerprint?

    public init() {}

    public func refreshDevices() {
        devices = Self.availableInputDevices()
        if let selectedDevice,
           let refreshed = devices.first(where: { $0.uid == selectedDevice.uid }) {
            self.selectedDevice = refreshed
        }
    }

    /// 默认选中最可能接着 EM258 的输入：耳机孔麦克风 > USB 声卡 > 其他外接设备。
    /// iPhone 连续互通麦克风虽然算“外接”，但不可能是 EM258，排在最后。
    public func preferredDevice() -> CalibrationInputDevice? {
        devices.first { $0.uid == "BuiltInHeadphoneInputDevice" }
            ?? devices.first { $0.transportType == kAudioDeviceTransportTypeUSB }
            ?? devices.first { $0.isExternal && !$0.isContinuityCamera }
            ?? devices.first
    }

    public func select(device: CalibrationInputDevice) {
        stop()
        selectedDevice = device
        publishSnapshot()
    }

    public func start(device: CalibrationInputDevice) async {
        stop()
        selectedDevice = device
        let attemptID = UUID()
        captureAttemptID = attemptID
        setStatus(.requestingPermission)
        publishSnapshot()
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            granted = true
        case .notDetermined:
            granted = await AVCaptureDevice.requestAccess(for: .audio)
        default:
            granted = false
        }
        guard !Task.isCancelled,
              captureAttemptID == attemptID,
              selectedDevice?.uid == device.uid else { return }
        guard granted else {
            setStatus(.noPermission)
            publishSnapshot()
            return
        }

        do {
            try configureEngine(device: device)
            setStatus(.running)
            updateTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.publishSnapshot() }
            }
            updateTimer?.tolerance = 0.025
            publishSnapshot()
        } catch {
            stopEngineOnly()
            setStatus(.failed(error.localizedDescription))
            publishSnapshot()
        }
    }

    public func stop() {
        captureAttemptID = nil
        updateTimer?.invalidate()
        updateTimer = nil
        stopEngineOnly()
        captureState.stateLock.lock()
        captureState.recentBroadbandLevels.removeAll(keepingCapacity: false)
        captureState.recentPeaks.removeAll(keepingCapacity: false)
        captureState.tapWasDetected = false
        captureState.status = .idle
        captureState.stateLock.unlock()
        captureState.sampleLock.lock()
        captureState.targetSamplesByChannel.removeAll(keepingCapacity: false)
        captureState.targetSampleRate = 0
        captureState.targetFrequencyHz = nil
        captureState.sampleLock.unlock()
        inputChainFingerprint = nil
        publishSnapshot()
    }

    public func beginFrequencyMeasurement(_ frequencyHz: Double) {
        captureState.sampleLock.lock()
        captureState.targetFrequencyHz = frequencyHz
        captureState.targetSamplesByChannel.removeAll(keepingCapacity: true)
        captureState.targetSampleRate = 0
        captureState.sampleLock.unlock()
    }

    public func finishFrequencyMeasurement(
        noiseFloorDBFS: Double? = nil
    ) -> CalibrationFrequencyMeasurement? {
        captureState.sampleLock.lock()
        let frequency = captureState.targetFrequencyHz
        let samplesByChannel = captureState.targetSamplesByChannel
        let sampleRate = captureState.targetSampleRate
        captureState.targetFrequencyHz = nil
        captureState.targetSamplesByChannel.removeAll(keepingCapacity: true)
        captureState.targetSampleRate = 0
        captureState.sampleLock.unlock()

        guard let frequency,
              let analysis = CalibrationFrequencyAnalyzer.analyze(
                  samplesByChannel: samplesByChannel,
                  sampleRate: sampleRate,
                  frequencyHz: frequency
              ) else { return nil }
        let noise = noiseFloorDBFS ?? snapshot.noiseFloorDBFS
        return CalibrationFrequencyMeasurement(
            frequencyHz: frequency,
            levelDBFS: analysis.levelDBFS,
            stabilityDB: analysis.stabilityDB,
            peakDBFS: analysis.peakDBFS,
            noiseFloorDBFS: noise,
            snrDB: analysis.levelDBFS - noise,
            sampleCount: analysis.sampleCount
        )
    }

    /// 宽带测量（绝对校准用）：复用频点测量的样本缓冲，结束时按 A 加权计算。
    public func beginBroadbandMeasurement() {
        beginFrequencyMeasurement(0)
    }

    public func finishBroadbandMeasurement() -> CalibrationBroadbandMeasurement? {
        captureState.sampleLock.lock()
        let samplesByChannel = captureState.targetSamplesByChannel
        let sampleRate = captureState.targetSampleRate
        captureState.targetFrequencyHz = nil
        captureState.targetSamplesByChannel.removeAll(keepingCapacity: true)
        captureState.targetSampleRate = 0
        captureState.sampleLock.unlock()

        guard sampleRate > 0,
              let longest = samplesByChannel.map(\.count).max(),
              longest >= Int(sampleRate) else { return nil }
        let meter = AWeightingMeter(sampleRate: sampleRate, channelCount: 1)
        var strongest = 0.0
        var peak = 0.0
        for channel in samplesByChannel {
            strongest = max(strongest, meter.rms(of: channel))
            peak = max(peak, Double(channel.lazy.map { abs($0) }.max() ?? 0))
        }
        return CalibrationBroadbandMeasurement(
            aWeightedDBFS: Self.dbFS(strongest),
            peakDBFS: Self.dbFS(peak),
            durationSeconds: Double(longest) / sampleRate
        )
    }

    public func matchesCurrentInputChain() -> Bool {
        guard let expected = inputChainFingerprint,
              let current = currentInputChainFingerprint() else { return false }
        return expected.matchesCurrentInputChain(current)
    }

    public func verifySelectedDeviceIsPresent() -> Bool {
        refreshDevices()
        guard let selectedDevice else { return false }
        let present = devices.contains { $0.uid == selectedDevice.uid }
        if !present {
            setStatus(.deviceChanged)
            publishSnapshot()
        }
        return present
    }

    private func configureEngine(device: CalibrationInputDevice) throws {
        stopEngineOnly()
        let engine = AVAudioEngine()
        self.engine = engine
        let inputNode = engine.inputNode
        guard let audioUnit = inputNode.audioUnit else {
            throw NSError(
                domain: "VolumeMonitor.CalibrationMicrophone",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "无法创建麦克风音频单元"]
            )
        }
        var deviceID = device.id
        let setResult = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioObjectID>.size)
        )
        guard setResult == noErr else {
            throw NSError(
                domain: "VolumeMonitor.CalibrationMicrophone",
                code: Int(setResult),
                userInfo: [NSLocalizedDescriptionKey: "无法选择输入设备（\(setResult)）"]
            )
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        let stream = inputFormat.streamDescription.pointee
        let standardPCM = inputFormat.isStandard
            && stream.mFormatID == kAudioFormatLinearPCM
            && stream.mBytesPerFrame > 0
            && stream.mBitsPerChannel > 0
        NSLog(
            "[CalibrationMicrophone] device=%@ id=%u setResult=%d sampleRate=%.1f channels=%u standardPCM=%@",
            device.uid,
            device.id,
            setResult,
            inputFormat.sampleRate,
            inputFormat.channelCount,
            standardPCM ? "yes" : "no"
        )
        guard CalibrationInputFormatValidator.isValid(
            sampleRate: inputFormat.sampleRate,
            channelCount: inputFormat.channelCount,
            isStandardPCM: standardPCM
        ) else {
            throw NSError(
                domain: "VolumeMonitor.CalibrationMicrophone",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "输入设备格式不可用（\(inputFormat.sampleRate) Hz，\(inputFormat.channelCount) 声道）"
                ]
            )
        }

        if tapInstalled {
            inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        let tapBlock = Self.makeTapBlock(captureState: captureState)
        inputNode.installTap(
            onBus: 0,
            bufferSize: 1_024,
            format: inputFormat,
            block: tapBlock
        )
        tapInstalled = true
        engine.prepare()
        try engine.start()
        inputChainFingerprint = makeInputChainFingerprint(device: device, format: inputFormat)
    }

    nonisolated private static func makeTapBlock(
        captureState: MicrophoneCaptureState
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            process(buffer, captureState: captureState)
        }
    }

    nonisolated private static func process(
        _ buffer: AVAudioPCMBuffer,
        captureState: MicrophoneCaptureState
    ) {
        guard let channels = buffer.floatChannelData else { return }
        let channelCount = Int(buffer.format.channelCount)
        let frameCount = Int(buffer.frameLength)
        guard channelCount > 0, frameCount > 0 else { return }

        var strongestRMS = 0.0
        var strongestPeak = 0.0

        for channel in 0..<channelCount {
            let samples = UnsafeBufferPointer(start: channels[channel], count: frameCount)
            var sumSquares = 0.0
            var peak = 0.0
            for sample in samples {
                let value = Double(sample)
                sumSquares += value * value
                peak = max(peak, abs(value))
            }
            strongestRMS = max(strongestRMS, sqrt(sumSquares / Double(frameCount)))
            strongestPeak = max(strongestPeak, peak)
        }

        let rmsDB = Self.dbFS(strongestRMS)
        let peakDB = Self.dbFS(strongestPeak)

        // 状态锁只覆盖几十个元素的环形读数，主线程刷新不会被样本写入拖住。
        captureState.stateLock.lock()
        captureState.recentBroadbandLevels.append(rmsDB)
        captureState.recentPeaks.append(peakDB)
        if captureState.recentBroadbandLevels.count > 30 {
            captureState.recentBroadbandLevels.removeFirst()
        }
        if captureState.recentPeaks.count > 30 { captureState.recentPeaks.removeFirst() }
        if let minimum = captureState.recentBroadbandLevels.min(),
           let maximum = captureState.recentBroadbandLevels.max(),
           maximum - minimum >= 6 {
            captureState.tapWasDetected = true
        }
        captureState.stateLock.unlock()

        captureState.sampleLock.lock()
        if captureState.targetFrequencyHz != nil {
            if captureState.targetSamplesByChannel.isEmpty {
                captureState.targetSamplesByChannel = Array(repeating: [], count: channelCount)
                captureState.targetSampleRate = buffer.format.sampleRate
            }
            if captureState.targetSamplesByChannel.count == channelCount,
               abs(captureState.targetSampleRate - buffer.format.sampleRate) < 0.5 {
                let sampleRate = buffer.format.sampleRate
                let maximumFrames = Int(sampleRate * 5)
                // 一次丢弃约 0.5 秒，避免每个回调都做一次 O(n) 的整体前移。
                let trimChunkFrames = max(1, Int(sampleRate / 2))
                for channel in 0..<channelCount {
                    // 直接原地写回，避免中间变量造成一次 5 秒样本的写时复制。
                    captureState.targetSamplesByChannel[channel].append(
                        contentsOf: UnsafeBufferPointer(start: channels[channel], count: frameCount)
                    )
                    let bufferedFrames = captureState.targetSamplesByChannel[channel].count
                    if bufferedFrames > maximumFrames {
                        let excess = bufferedFrames - maximumFrames + trimChunkFrames
                        captureState.targetSamplesByChannel[channel].removeFirst(
                            min(bufferedFrames, excess)
                        )
                    }
                }
            }
        }
        captureState.sampleLock.unlock()
    }

    private func publishSnapshot() {
        captureState.stateLock.lock()
        let levels = captureState.recentBroadbandLevels
        let peaks = captureState.recentPeaks
        let currentStatus = captureState.status
        let tapDetected = captureState.tapWasDetected
        captureState.stateLock.unlock()

        let rms = levels.last ?? -96
        let peak = peaks.last ?? -96
        let sorted = levels.sorted()
        let noiseIndex = sorted.isEmpty ? 0 : min(sorted.count - 1, sorted.count / 10)
        let noiseFloor = sorted.isEmpty ? -96 : sorted[noiseIndex]
        let change = ((levels.max() ?? -96) - (levels.min() ?? -96))
        snapshot = CalibrationMicrophoneSnapshot(
            status: currentStatus,
            device: selectedDevice,
            rmsDBFS: rms,
            peakDBFS: peak,
            clipping: peak > -3,
            noiseFloorDBFS: noiseFloor,
            stabilityDB: CalibrationFrequencyAnalyzer.standardDeviation(Array(levels.suffix(10))),
            inputChangeDB: change,
            tapDetected: tapDetected
        )
    }

    private func setStatus(_ newStatus: CalibrationMicrophoneStatus) {
        captureState.stateLock.lock()
        captureState.status = newStatus
        captureState.stateLock.unlock()
    }

    private func stopEngineOnly() {
        guard let engine else {
            tapInstalled = false
            return
        }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        engine.reset()
        self.engine = nil
    }

    nonisolated private static func dbFS(_ linear: Double) -> Double {
        guard linear > 0.000_015_848_9 else { return -96 }
        return min(0, max(-96, 20 * log10(linear)))
    }

    private func currentInputChainFingerprint() -> CalibrationInputChainFingerprint? {
        guard let selectedDevice, let engine else { return nil }
        return makeInputChainFingerprint(
            device: selectedDevice,
            format: engine.inputNode.outputFormat(forBus: 0)
        )
    }

    private func makeInputChainFingerprint(
        device: CalibrationInputDevice,
        format: AVAudioFormat
    ) -> CalibrationInputChainFingerprint {
        let stream = format.streamDescription.pointee
        let description = [
            stream.mFormatID,
            stream.mFormatFlags,
            stream.mBytesPerPacket,
            stream.mFramesPerPacket,
            stream.mBytesPerFrame,
            stream.mBitsPerChannel,
            format.isInterleaved ? 1 : 0
        ].map(String.init).joined(separator: ":")
        return CalibrationInputChainFingerprint(
            deviceUID: device.uid,
            sampleRate: format.sampleRate,
            channelCount: Int(format.channelCount),
            formatDescription: description,
            inputGainScalar: CoreAudioPropertyReader.readInputGain(deviceID: device.id)
        )
    }

    private static func availableInputDevices() -> [CalibrationInputDevice] {
        CoreAudioPropertyReader.allDeviceIDs().compactMap { deviceID in
            guard CoreAudioPropertyReader.inputChannelCount(deviceID: deviceID) > 0,
                  let uid = CoreAudioPropertyReader.readString(
                      objectID: deviceID,
                      selector: kAudioDevicePropertyDeviceUID
                  ),
                  // 本应用自己创建的系统音频 / 按 App 统计聚合设备不是麦克风。
                  !uid.hasPrefix("com.volumemonitor."),
                  let name = CoreAudioPropertyReader.readString(
                      objectID: deviceID,
                      selector: kAudioObjectPropertyName
                  ) else {
                return nil
            }
            return CalibrationInputDevice(
                id: deviceID,
                uid: uid,
                name: name,
                transportType: CoreAudioPropertyReader.readUInt32(
                    objectID: deviceID,
                    selector: kAudioDevicePropertyTransportType
                ) ?? 0
            )
        }.sorted {
            if $0.isExternal != $1.isExternal { return $0.isExternal && !$1.isExternal }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
