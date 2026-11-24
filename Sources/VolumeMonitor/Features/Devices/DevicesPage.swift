import SwiftUI
import VolumeMonitorCore

struct DevicesPage: View {
    @ObservedObject var settings: SettingsViewModel
    @ObservedObject var devices: DevicesModel
    let onShowCalibration: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("设备与校准")
                            .font(.system(size: 20, weight: .semibold))
                        Text("档案按 CoreAudio 设备 UID 绑定")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.inkTertiary)
                    }
                    Spacer()
                    Button("导入档案…") { settings.importProfiles() }
                        .controlSize(.regular)
                    Button("导出档案…") { settings.exportProfiles() }
                        .controlSize(.regular)
                }
                .appearAnimation()

                ForEach(Array(devices.cards.enumerated()), id: \.element.id) { index, card in
                    DeviceCard(
                        card: card,
                        onCalibrate: onShowCalibration,
                        onQuickSetup: { settings.showQuickSetup = true },
                        onEdit: { settings.beginEditing(deviceUID: card.deviceUID) }
                    )
                    .appearAnimation(delay: 0.04 * Double(min(index + 1, 6)))
                }

                Text("导出的档案包含全部设备参数与 EM258 实测校准，换机直接导入即可。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 92)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct DeviceCard: View {
    let card: DeviceCardInfo
    let onCalibrate: () -> Void
    let onQuickSetup: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        if card.isCurrent {
                            Circle()
                                .fill(card.badgeStyle == .warning ? Theme.caution : Theme.safe)
                                .frame(width: 7, height: 7)
                        }
                        Text(card.title)
                            .font(.system(size: 15, weight: .semibold))
                        Text(card.badge)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(badgeForeground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(badgeBackground, in: Capsule())
                    }
                    Text(card.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .padding(.leading, card.isCurrent ? 15 : 0)
                }
                Spacer(minLength: 12)
                actionButtons
            }

            if !card.facts.isEmpty || !card.frequencyPoints.isEmpty {
                HairlineDivider()
                if card.frequencyPoints.count >= 2 {
                    HStack(alignment: .center, spacing: 20) {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)
                            ],
                            spacing: 12
                        ) {
                            ForEach(Array(card.facts.enumerated()), id: \.offset) { _, fact in
                                factItem(label: fact.label, value: fact.value)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HairlineDivider(axis: .vertical)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("EM258 实测频响")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Theme.inkSecondary)
                                Spacer()
                                Text("\(card.frequencyPoints.count) 点")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(Theme.inkTertiary)
                            }
                            FrequencyResponseThumbnail(points: card.frequencyPoints)
                        }
                        .frame(width: 220)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: min(max(card.facts.count, 2), 4)),
                        spacing: 12
                    ) {
                        ForEach(Array(card.facts.enumerated()), id: \.offset) { _, fact in
                            factItem(label: fact.label, value: fact.value)
                        }
                    }
                }
            }

            if !card.checks.isEmpty || card.issue != nil || (!card.isCurrent && card.hasProfile) {
                HairlineDivider()
                VStack(alignment: .leading, spacing: 5) {
                    if !card.checks.isEmpty {
                        Text(card.checks.joined(separator: " · "))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    if let issue = card.issue {
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.caution)
                    }
                    if !card.isCurrent && card.hasProfile {
                        Text("切换到该输出设备后可进行 EM258 校准")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.inkTertiary)
                    }
                }
            }
        }
        .card(padding: 20)
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 8) {
            if !card.hasProfile {
                Button("手动填写…", action: onEdit)
                Button("快速设置…", action: onQuickSetup)
                    .buttonStyle(.borderedProminent)
            } else {
                Button("编辑参数…", action: onEdit)
                if card.canCalibrate {
                    Button(card.checks.isEmpty ? "开始校准…" : "重新校准…", action: onCalibrate)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func factItem(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.inkTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    private var badgeBackground: Color {
        switch card.badgeStyle {
        case .warning: Theme.caution.opacity(0.14)
        case .measured, .calibrated, .neutral: Theme.badgeFill
        }
    }

    private var badgeForeground: Color {
        switch card.badgeStyle {
        case .warning: Theme.caution
        case .measured, .calibrated: Theme.ink
        case .neutral: Theme.inkSecondary
        }
    }
}
