import SwiftUI

struct PopoverFooterIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    @StateObject private var hovering = ViewState(false)

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering.value ? .primary : Theme.inkSecondary)
                .frame(width: 28, height: 26)
                .background(
                    hovering.value ? Theme.hoverFill : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct PopoverFooterTextButton: View {
    let title: String
    let systemName: String?
    let action: () -> Void
    @StateObject private var hovering = ViewState(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 11, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(hovering.value ? .primary : Theme.inkSecondary)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                hovering.value ? Theme.hoverFill : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }
}

struct PopoverFooterMoreMenu: View {
    let actions: PopoverActions
    @StateObject private var hovering = ViewState(false)

    var body: some View {
        Menu {
            Button("打开主窗口", action: actions.showOverview)
            Button("设备与校准", action: actions.showDevices)
            Divider()
            Button("退出音量监测", action: actions.quit)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering.value ? .primary : Theme.inkSecondary)
                .frame(width: 24, height: 26)
                .background(
                    hovering.value ? Theme.hoverFill : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering.value = $0 }
        .help("更多")
        .accessibilityLabel("更多")
    }
}
