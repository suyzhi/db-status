import SwiftUI
import VolumeMonitorCalibration

struct MicrophoneCalibrationStep: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel
    @ObservedObject private var microphone: CalibrationMicrophoneMonitor

    init(viewModel: CalibrationWizardViewModel) {
        self.viewModel = viewModel
        microphone = viewModel.microphone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CalibrationStepHeader(
                systemImage: "mic",
                title: "检测校准麦克风",
                detail: "选择接 EM258 的输入设备（通常是“外置麦克风”），开始检测后轻触一下咪头，确认电平明显变化。"
            )
            if let issue = viewModel.prerequisiteIssue {
                CalibrationCheckRow(text: issue, ok: false)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("输入设备", selection: Binding(
                        get: { viewModel.selectedInputUID },
                        set: { viewModel.selectInput(uid: $0) }
                    )) {
                        ForEach(microphone.devices) { device in
                            Text(device.isExternal ? "\(device.name)（外接）" : device.name).tag(device.uid)
                        }
                    }
                    .frame(maxWidth: 320)
                    .disabled(viewModel.isBusy || microphone.devices.isEmpty)
                    Spacer()
                    Button(microphone.snapshot.status == .running ? "重新检测" : "开始检测") {
                        viewModel.beginMicrophoneDetection()
                    }
                    .disabled(
                        viewModel.isBusy
                            || microphone.devices.isEmpty
                            || viewModel.prerequisiteIssue != nil
                            || microphone.snapshot.status == .requestingPermission
                    )
                }
                CalibrationMicLevelBar(rms: microphone.snapshot.rmsDBFS, peak: microphone.snapshot.peakDBFS)
                HStack(spacing: 18) {
                    stat("RMS", microphone.snapshot.rmsDBFS)
                    stat("峰值", microphone.snapshot.peakDBFS)
                    stat("底噪", microphone.snapshot.noiseFloorDBFS)
                    Spacer()
                    Label(statusText, systemImage: statusIcon)
                        .font(.callout)
                        .foregroundStyle(statusColor)
                        .contentTransition(.opacity)
                        .animation(.easeInOut, value: statusText)
                }
            }
            .card()
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("下一步") { viewModel.goToInstallation() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!microphone.snapshot.inputIsUsable || !microphone.snapshot.tapDetected || viewModel.prerequisiteIssue != nil)
            }
        }
    }

    private func stat(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(String(format: "%.1f dBFS", value)).font(.callout.monospacedDigit())
        }
    }

    private var statusText: String {
        if microphone.snapshot.clipping { return "输入接近削波，请降低输入增益" }
        if microphone.snapshot.tapDetected { return "已确认 EM258 响应" }
        switch microphone.snapshot.status {
        case .running: return "等待轻触确认"
        case .noPermission: return "麦克风权限未授权"
        case .requestingPermission: return "正在请求麦克风权限"
        case .deviceChanged: return "输入设备已变化"
        case .failed(let message): return message
        case .idle: return "尚未开始检测"
        }
    }

    private var statusIcon: String {
        microphone.snapshot.tapDetected && !microphone.snapshot.clipping ? "checkmark.circle.fill" : "hand.tap"
    }

    private var statusColor: Color {
        microphone.snapshot.tapDetected && !microphone.snapshot.clipping ? Theme.safe : Theme.caution
    }
}

struct InstallationCalibrationStep: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CalibrationStepHeader(
                systemImage: "ear",
                title: "固定耳机和麦克风",
                detail: "像平时一样戴好耳机，把 EM258 放在耳罩内、尽量靠近耳道入口。后面所有测量都要保持这个位置。"
            )
            VStack(alignment: .leading, spacing: 12) {
                row("ear", "EM258 贴近耳道入口，咪头朝向耳机单元")
                row("headphones", "耳垫完整贴合，不要被线材顶开")
                row("hand.raised", "测试过程中不要移动耳机和咪头")
                row("speaker.wave.2", "测试音从低电平淡入，单点几秒，全程不超过 90 dB")
            }
            .card()
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("我已固定完成") { viewModel.step = .frequency }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 22)
            Text(text).font(.callout)
        }
    }
}
