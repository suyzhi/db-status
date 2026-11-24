import AppKit
import SwiftUI
import VolumeMonitorCore

struct QuickSetupWizardView: View {
    @ObservedObject var viewModel: QuickSetupWizardViewModel
    let onSaved: () -> Void
    let onCancel: () -> Void

    private var stepTitle: String {
        switch viewModel.step {
        case .kind: "选择耳机类型"
        case .wired: "选择你的型号"
        case .bluetooth: "实测系统音量与响度"
        case .confirm: "确认并绑定"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("快速设置 · \(stepTitle)")
                    .font(.headline)
                Spacer()
                Button("取消") { onCancel() }
                    .buttonStyle(.link)
            }

            Divider()

            switch viewModel.step {
            case .kind: kindStep
            case .wired: wiredStep
            case .bluetooth: bluetoothStep
            case .confirm: confirmStep
            }

            if !viewModel.message.isEmpty {
                Text(viewModel.message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()
            HStack {
                if viewModel.step != .kind {
                    Button("上一步") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            viewModel.step = viewModel.step == .confirm
                                ? (viewModel.selectedKind == .wiredHeadphones ? .wired : .bluetooth)
                                : .kind
                        }
                    }
                }
                Spacer()
                if viewModel.step == .confirm {
                    Button("保存并绑定当前设备") {
                        if viewModel.save() { onSaved() }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("下一步") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            switch viewModel.step {
                            case .kind:
                                viewModel.step = viewModel.selectedKind == .wiredHeadphones ? .wired : .bluetooth
                            case .wired, .bluetooth:
                                viewModel.step = .confirm
                            case .confirm:
                                break
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!viewModel.canSave)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    @ViewBuilder
    private var kindStep: some View {
        VStack(spacing: 10) {
            kindCard(
                title: "有线耳机",
                subtitle: "数据来自厂商规格，1 分钟内完成",
                isSelected: viewModel.selectedKind == .wiredHeadphones
            ) {
                viewModel.selectedKind = .wiredHeadphones
            }
            kindCard(
                title: "蓝牙耳机或音箱",
                subtitle: "需要 2~3 分钟，用手机分贝仪实测",
                isSelected: viewModel.selectedKind == .calibratedDevice
            ) {
                viewModel.selectedKind = .calibratedDevice
            }
        }
    }

    private func kindCard(
        title: String,
        subtitle: String,
        isSelected: Bool,
        onSelect: @escaping () -> Void
    ) -> some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.12)
                            : Color(nsColor: .controlBackgroundColor)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                        lineWidth: 1.5
                    )
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var wiredStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("选择与你的耳机最接近的型号（参数均为官方标称，估算会标注为“参考值”）：")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(WiredPreset.library) { preset in
                presetRow(preset)
            }
            Button("我的型号不在列表中 → 去高级选项手动填写") {
                onCancel()
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    private func presetRow(_ preset: WiredPreset) -> some View {
        Button {
            viewModel.selectedPreset = preset
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(preset.manufacturer) \(preset.name)")
                        .font(.body)
                    Text(preset.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.selectedPreset?.id == preset.id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        viewModel.selectedPreset?.id == preset.id
                            ? Color.accentColor.opacity(0.12)
                            : Color(nsColor: .controlBackgroundColor)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var bluetoothStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("耳机戴好（音箱摆平时听歌的位置），用手机装一个免费分贝仪 App（如 Decibel X），把手机放在耳旁 / 聆听位置。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("依次把系统音量调到 25%、50%、100%（菜单栏弹窗或键盘音量键），每次稳定 3 秒后记下一个 dBA 读数：")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(0..<3, id: \.self) { index in
                let labels = ["25% 音量", "50% 音量", "100% 音量"]
                HStack {
                    Text(labels[index]).frame(width: 90, alignment: .leading)
                    TextField("如 62", text: $viewModel.btReadingsString[index])
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 120)
                    Text("dBA").foregroundStyle(.secondary)
                    Spacer()
                }
            }
            Text("三个档位都填效果最好；至少填一个即可开始估算（档位越少精度越低）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var confirmStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            summaryRow("设备", value: viewModel.deviceName)
            summaryRow("类型", value: viewModel.selectedKind?.displayName ?? "")
            switch viewModel.selectedKind {
            case .wiredHeadphones:
                summaryRow("型号", value: viewModel.selectedPreset.map { "\($0.manufacturer) \($0.name) — \($0.summary)" } ?? "")
                summaryRow("说明", value: "按典型 1.0 Vrms 输出估算；可在高级选项微调最大输出与音量曲线。")
            case .calibratedDevice:
                summaryRow("校准点", value: viewModel.btReadings
                    .map { String(format: "%.0f%% = %.0f dBA", $0.scalar * 100, $0.dba) }
                    .joined(separator: " · "))
                TextField("档案名称", text: $viewModel.profileName)
                    .textFieldStyle(.roundedBorder)
            case nil:
                EmptyView()
            }
            Text("保存后，本设备将立即开始 dBA 估算。已有档案会被覆盖。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func summaryRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).frame(width: 60, alignment: .leading).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
            Spacer()
        }
    }
}
