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

/// 触发底栏「更多」浮层的纯 SwiftUI 按钮。
/// 刻意避开 SwiftUI `Menu` / `NSMenu`：在 `.transient` `NSPopover` 内弹出原生菜单会进入
/// 同步模态 `NSEventTrackingRunLoopMode` 并与 `MenuPresentationBridge` 冲突，导致弹窗冻结。
struct PopoverFooterMoreButton: View {
    let isOpen: Bool
    let action: () -> Void
    @StateObject private var hovering = ViewState(false)

    var body: some View {
        Button(action: action) {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isOpen || hovering.value ? .primary : Theme.inkSecondary)
                .frame(width: 24, height: 26)
                .background(
                    isOpen || hovering.value ? Theme.hoverFill : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
        .help("更多")
        .accessibilityLabel("更多")
    }
}

/// 弹窗内悬浮的「更多」菜单面板（不新建窗口、不进入模态事件追踪循环，实时波形与读数保持流畅）。
struct PopoverMoreMenuOverlay: View {
    let actions: PopoverActions
    let onDismiss: () -> Void
    let onSelectAction: (() -> Void) -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // 点击浮层外任意位置收起菜单
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)

            // 支持按 Esc 收起菜单
            Button("") { onDismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                PopoverMoreMenuItem(title: "打开主窗口", systemName: "macwindow") {
                    onSelectAction(actions.showOverview)
                }
                PopoverMoreMenuItem(title: "设备与校准", systemName: "headphones") {
                    onSelectAction(actions.showDevices)
                }
                HairlineDivider()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                PopoverMoreMenuItem(title: "退出音量监测", systemName: "power", isDestructive: true) {
                    onSelectAction(actions.quit)
                }
            }
            .padding(5)
            .frame(width: 152)
            .background(Theme.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
            .padding(.trailing, 10)
            .padding(.bottom, 44)
        }
    }
}

private struct PopoverMoreMenuItem: View {
    let title: String
    let systemName: String
    var isDestructive = false
    let action: () -> Void
    @StateObject private var hovering = ViewState(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemName)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 14, alignment: .center)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                hoverBackground,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }

    private var foregroundColor: Color {
        if isDestructive {
            return hovering.value ? Theme.loud : Theme.ink
        }
        return hovering.value ? .primary : Theme.ink
    }

    private var hoverBackground: Color {
        guard hovering.value else { return .clear }
        return isDestructive ? Theme.loud.opacity(0.10) : Theme.hoverFill
    }
}
