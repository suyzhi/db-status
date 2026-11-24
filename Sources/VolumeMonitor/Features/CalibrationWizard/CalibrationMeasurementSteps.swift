import SwiftUI
import VolumeMonitorCalibration
import VolumeMonitorCore

struct FrequencyCalibrationStep: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel
    private static let labels = ["63", "125", "250", "500", "1k", "2k", "4k", "8k", "12k"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CalibrationStepHeader(
                systemImage: "waveform",
                title: "自动频响测试",
                detail: "在 50% 音量依次测量 63 Hz 到 12 kHz 的 9 个频点，约几十秒。每个频点淡入、等待稳定、测量后淡出；噪声或不稳定只会重测当前点。"
            )
            VStack(alignment: .leading, spacing: 12) {
                CalibrationPointChips(labels: Self.labels.map { $0 + " Hz" }, done: done, active: viewModel.isBusy)
                Text("8/12 kHz 信噪比不足时会自动跳过，并以 4 kHz 附近的点截止，不影响主频段。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .card()
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(viewModel.isBusy ? "测试中…" : "开始测试") { viewModel.beginFrequencyTest() }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isBusy)
            }
        }
    }

    private var done: Int {
        if viewModel.frequencyResult != nil { return Self.labels.count }
        guard viewModel.isBusy else { return 0 }
        return min(Self.labels.count - 1, Int(viewModel.progressFraction * Double(Self.labels.count)))
    }
}

struct VolumeCalibrationStep: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel

    private var labels: [String] {
        CalibrationProfile.requiredVolumes.map { CalibrationMeasurementEngine.percentText($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CalibrationStepHeader(
                systemImage: "speaker.wave.3",
                title: "自动音量测试",
                detail: "保持 EM258 和耳机不动，软件会把系统音量依次调到 25%~100%，每档测一次 1 kHz，约 1 分钟。测到 100% 才能不依赖估算曲线换算绝对声压。"
            )
            VStack(alignment: .leading, spacing: 12) {
                CalibrationPointChips(labels: labels, done: done, active: viewModel.isBusy)
                Text("高音量点先用约 80 dB 的测试音，信噪比不够时才提高，整个过程不超过 90 dB。测完会恢复你原来的音量。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .card()
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(viewModel.isBusy ? "测试中…" : "开始测试") { viewModel.beginVolumeTest() }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isBusy)
            }
        }
    }

    private var done: Int {
        if viewModel.volumeResult != nil { return labels.count }
        guard viewModel.isBusy else { return 0 }
        return min(labels.count - 1, Int(viewModel.progressFraction * Double(labels.count)))
    }
}

struct ValidationCalibrationStep: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CalibrationStepHeader(
                systemImage: "checkmark.seal",
                title: "验证",
                detail: "用没参与建模的 60% 音量独立测一次，检查音量曲线能不能预测它。"
            )
            if viewModel.isBusy && viewModel.validationResult == nil {
                Text("正在验证…").foregroundStyle(.secondary)
            } else if let validation = viewModel.validationResult {
                VStack(alignment: .leading, spacing: 10) {
                    CalibrationCheckRow(text: "频率响应已实测（\(viewModel.frequencyResult?.points.count ?? 0) 点）")
                    CalibrationCheckRow(text: "系统音量曲线已实测（\(viewModel.volumeResult?.points.count ?? 0) 点，25%~100%）")
                    CalibrationCheckRow(
                        text: String(format: "60%% 验证误差 %.2f dB · %@", validation.absoluteErrorDB, validationText(validation.absoluteErrorDB)),
                        ok: validation.absoluteErrorDB <= 2
                    )
                }
                .card()
                .fixedSize(horizontal: false, vertical: true)
                if let quality = viewModel.currentQuality {
                    HStack(spacing: 14) {
                        metric("数据质量", quality.grade.displayName)
                        metric("最低信噪比", String(format: "%.1f dB", quality.minimumSNRDB))
                        metric("最大波动", String(format: "%.2f dB", quality.maximumStabilityDB))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if viewModel.saved {
                    CalibrationSavedBanner(message: viewModel.progressMessage)
                } else {
                    Text("下一步用手机给 EM258 定刻度，得到耳边的实测绝对声压（推荐）；跳过则绝对值按耳机灵敏度和最大输出换算。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        if validation.absoluteErrorDB > 2.0 {
                            Button("重新测试音量曲线") { viewModel.retryVolumeCurve() }
                                .disabled(viewModel.isBusy)
                        }
                        Spacer()
                        Button("跳过，按耳机参数保存") { viewModel.saveCalibration() }
                            .disabled(!viewModel.canSaveCalibration)
                        Button("下一步：手机对标") { viewModel.goToAbsoluteStep() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!viewModel.canSaveCalibration)
                    }
                }
            } else {
                Text("等待音量测试完成。").foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold).monospacedDigit())
        }
        .card(padding: 12)
    }

    private func validationText(_ error: Double) -> String {
        if error <= 1.0 { return "通过" }
        if error <= 2.0 { return "可用，但误差偏大" }
        return "未通过，请重测音量曲线"
    }
}

struct AbsoluteCalibrationStep: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CalibrationStepHeader(
                systemImage: "iphone.gen3",
                title: "手机对标绝对声压",
                detail: "用手机自带麦克风作参考（精度约 ±2 dB），给 EM258 定刻度。不要把 EM258 插到手机上。"
            )
            if !viewModel.speakerAvailable {
                CalibrationCheckRow(text: "找不到 MacBook 内置扬声器，这一步无法进行；可以按耳机参数保存。", ok: false)
            }
            VStack(alignment: .leading, spacing: 10) {
                instruction(1, "cable.connector", "摘下耳机放一边，但耳机和 EM258 都保持插在转接头上")
                instruction(2, "iphone", "EM258 用胶带贴在手机底部麦克风旁，一起朝向 MacBook 扬声器，相距 30~50 cm，放在桌上")
                instruction(3, "app.badge", "手机打开 NIOSH SLM（或其他声级计 App），设为 A 计权")
                instruction(4, "play.circle", "点下方按钮播放约 20 秒粉红噪声，读数稳定后记下手机中间的大数字")
            }
            .card()
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) {
                Button(viewModel.isBusy ? "测量中…" : "播放粉红噪声并测量") {
                    viewModel.beginAcousticReference()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isBusy || !viewModel.speakerAvailable)
                if let measurement = viewModel.acousticMeasurement {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(
                            format: "EM258 %.2f dBFS(A) · 波动 %.2f dB · 信噪比 %.1f dB",
                            measurement.microphoneAWeightedDBFS,
                            measurement.stabilityDB,
                            measurement.snrDB
                        ))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        HStack {
                            TextField("手机读数 dBA", text: $viewModel.phoneReadingText)
                                .frame(width: 110)
                            TextField("手机型号 · App", text: $viewModel.phoneDescription)
                        }
                        comparison
                    }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .animation(.easeOut(duration: 0.3), value: viewModel.acousticMeasurement)
            if viewModel.saved {
                CalibrationSavedBanner(message: viewModel.progressMessage)
            } else {
                HStack {
                    Spacer()
                    Button("不用手机，按耳机参数保存") { viewModel.saveCalibration() }
                        .disabled(viewModel.isBusy || !viewModel.canSaveCalibration)
                    Button("保存校准（实测绝对值）") { viewModel.saveCalibration(useAcousticReference: true) }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.measuredFullScaleAtReference == nil)
                }
            }
        }
    }

    private func instruction(_ number: Int, _ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Theme.accent, in: Circle())
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 20)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var comparison: some View {
        if let measured = viewModel.measuredFullScaleAtReference {
            if let spec = viewModel.specFullScaleAtReference {
                let delta = measured - spec
                Label(
                    String(format: "50%% 音量满幅：实测 %.1f dB · 规格推算 %.1f dB · 相差 %+.1f dB", measured, spec, delta),
                    systemImage: abs(delta) > 6 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .font(.callout.monospacedDigit())
                .foregroundStyle(abs(delta) > 6 ? Theme.caution : Theme.safe)
                if abs(delta) > 6 {
                    Text("差异超过 6 dB：请确认手机读数、EM258 贴在手机麦克风旁、两者离扬声器距离一致。确认无误仍可保存。")
                        .font(.caption)
                        .foregroundStyle(Theme.caution)
                }
            } else {
                Text(String(format: "50%% 音量满幅：实测 %.1f dB", measured)).font(.callout.monospacedDigit())
            }
        } else if !viewModel.phoneReadingText.isEmpty {
            Text("请输入 40~110 之间的数字").font(.caption).foregroundStyle(Theme.caution)
        }
    }
}
