import Foundation

extension CalibrationProfile {
    public var volumeCurveCoversFullScale: Bool {
        volumeCalibrationUsable && volumePoints.contains { abs($0.systemVolume - 1) < 0.002 }
    }

    /// 实测频响（相对 1 kHz）。频响校准不可用时返回 nil。
    public func frequencyResponseDB(at frequencyHz: Double) -> Double? {
        guard frequencyCalibrationUsable,
              let response = FrequencyResponseInterpolator(points: frequencyPoints) else { return nil }
        return response.responseDB(at: frequencyHz)
    }

    /// FFT 频响校准没跑起来时的保守补偿：按粉红噪声（每倍频程等能量）经 A 加权，
    /// 实测频响相对"平直耳机"多出的能量。只取正值——回退时宁可高估。
    public var frequencyFallbackCompensationDB: Double {
        guard frequencyCalibrationUsable,
              let response = FrequencyResponseInterpolator(points: frequencyPoints) else { return 0 }
        let aWeighting = AWeightingMeter(sampleRate: 48_000, channelCount: 1)
        var flat = 0.0
        var shaped = 0.0
        var frequency = 31.5
        while frequency <= 16_000 {
            let weight = pow(10, aWeighting.frequencyResponseDB(at: frequency) / 10)
            flat += weight
            shaped += weight * pow(10, response.responseDB(at: frequency) / 10)
            frequency *= pow(2, 1.0 / 6)
        }
        guard flat > 0, shaped > 0 else { return 0 }
        return max(0, 10 * log10(shaped / flat))
    }

    public var frequencyCalibrationUsable: Bool {
        frequencyCalibrationValid && frequencyValidationIssue == nil && commonValidationIssue == nil
    }

    public var volumeCalibrationUsable: Bool {
        volumeCalibrationValid && volumeValidationIssue == nil && commonValidationIssue == nil
    }

    public var isUsable: Bool {
        frequencyCalibrationUsable || volumeCalibrationUsable
    }

    public var commonValidationIssue: String? {
        guard Self.supportedVersions.contains(version) else { return "不支持的校准版本 \(version)" }
        guard !headphoneName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "耳机名称为空"
        }
        guard !outputDeviceUID.isEmpty else { return "输出设备 UID 为空" }
        guard (0...1).contains(referenceVolume), referenceVolume.isFinite else {
            return "参考音量无效"
        }
        guard testSignalRMSDBFS.isFinite, testSignalRMSDBFS <= 0 else {
            return "测试信号电平无效"
        }
        let qualityValues = [quality.averageStabilityDB, quality.maximumStabilityDB, quality.minimumSNRDB]
        guard qualityValues.allSatisfy(\.isFinite),
              quality.relativeValidationErrorDB?.isFinite != false else {
            return "质量数据包含非有限数值"
        }
        return nil
    }

    public var frequencyValidationIssue: String? {
        guard frequencyCalibrationValid else { return nil }
        guard frequencyPoints.allSatisfy({
            $0.frequencyHz.isFinite && $0.frequencyHz > 0 &&
            $0.relativeDB.isFinite && $0.stabilityDB.isFinite &&
            $0.measuredLevelDBFS?.isFinite != false
        }) else { return "频率校准包含无效数值" }
        let sorted = frequencyPoints.sorted { $0.frequencyHz < $1.frequencyHz }
        guard zip(sorted, sorted.dropFirst()).allSatisfy({ $0.frequencyHz < $1.frequencyHz }) else {
            return "频率点重复"
        }
        // 必备频段：63 Hz ~ 4 kHz（听力安全的主频段）。8/12 kHz 属可选——
        // 开放式大耳等设备高频输出不足时允许跳过（测量端已完成电平补偿
        // 与多轮重试），曲线在最后一个有效频点处按该点值延伸。
        let mandatory: [Double] = [63, 125, 250, 500, 1_000, 2_000, 4_000]
        guard sorted.count >= mandatory.count,
              sorted.allSatisfy({ point in
                  Self.requiredFrequenciesHz.contains { abs($0 - point.frequencyHz) < 0.5 }
              }) else {
            return "频率点数量不足或包含未定义频点"
        }
        for expected in mandatory {
            guard sorted.contains(where: { abs($0.frequencyHz - expected) < 0.5 }) else {
                return "缺少 \(Int(expected)) Hz 频率点"
            }
        }
        guard let reference = sorted.first(where: { abs($0.frequencyHz - 1_000) < 0.5 }),
              abs(reference.relativeDB) <= 0.2 else {
            return "1 kHz 频率点没有归一化为 0 dB"
        }
        // 归一化一致性审计：具有原始读数与测试音电平的点，其 relativeDB 必须等于
        // (本点原始 dB − 参考原始 dB) − (本点信号 dB − 参考信号 dB)。
        if let referenceMic = reference.measuredLevelDBFS,
           let referenceSignal = reference.signalRMSDBFS {
            for point in sorted where point.frequencyHz != reference.frequencyHz {
                guard let mic = point.measuredLevelDBFS,
                      let signal = point.signalRMSDBFS else { continue }
                let expected = (mic - referenceMic) - (signal - referenceSignal)
                if abs(expected - point.relativeDB) > 0.1 {
                    return "\(Int(point.frequencyHz)) Hz 频响数据与原始读数/测试音电平不一致"
                }
            }
        }
        return nil
    }

    public var volumeValidationIssue: String? {
        guard volumeCalibrationValid else { return nil }
        guard volumePoints.allSatisfy({
            $0.systemVolume.isFinite && (0...1).contains($0.systemVolume) &&
            $0.relativeDB.isFinite && $0.stabilityDB.isFinite &&
            $0.measuredLevelDBFS?.isFinite != false
        }) else { return "音量校准包含无效数值" }
        let sorted = volumePoints.sorted { $0.systemVolume < $1.systemVolume }
        guard zip(sorted, sorted.dropFirst()).allSatisfy({ $1.systemVolume - $0.systemVolume >= 0.002 }) else {
            return "音量点重复"
        }
        // 覆盖到 100% 的按全量程要求；否则按 v1 的 30/50/70% 要求。允许额外的音量点。
        let fullScale = sorted.contains { abs($0.systemVolume - 1) < 0.002 }
        let required = fullScale ? Self.requiredVolumes : Self.legacyVolumes
        for expected in required {
            guard sorted.contains(where: { abs($0.systemVolume - expected) < 0.002 }) else {
                return "缺少 \(Int((expected * 100).rounded()))% 音量点"
            }
        }
        // 原始读数一致性：音量升高时麦克风电平不应大幅下降（测试音可能因削波
        // 回退几 dB，但 12 dB 以上的下跌说明该点未真正以目标音量播放）。
        var previousMic: Double?
        for point in sorted {
            guard let mic = point.measuredLevelDBFS else { continue }
            if let previousMic, mic < previousMic - 12 {
                return "\(Int(point.systemVolume * 100))% 音量点实测麦克风读数反而低于上一档，音量曲线不可信"
            }
            previousMic = mic
        }
        guard zip(sorted, sorted.dropFirst()).allSatisfy({ $0.relativeDB <= $1.relativeDB }) else {
            return "实测音量曲线不是单调递增"
        }
        guard let reference = sorted.first(where: { abs($0.systemVolume - referenceVolume) < 0.002 }),
              abs(reference.relativeDB) <= 0.2 else {
            return "参考音量没有归一化为 0 dB"
        }
        guard CalibrationValidationPolicy.canSave(
            relativeValidationErrorDB: quality.relativeValidationErrorDB
        ) else {
            return "相对音量曲线验证误差超过 2 dB"
        }
        return nil
    }

    public var absoluteValidationIssue: String? {
        guard absoluteCalibrationMode == .acousticReference else { return nil }
        guard let acousticReference else { return "缺少绝对校准数据" }
        guard volumeCalibrationValid else { return "绝对校准需要有效的音量曲线" }
        return acousticReference.validationIssue
    }

    public var validationIssues: [String] {
        [
            commonValidationIssue,
            frequencyValidationIssue,
            volumeValidationIssue,
            absoluteValidationIssue
        ].compactMap { $0 }
    }
}
