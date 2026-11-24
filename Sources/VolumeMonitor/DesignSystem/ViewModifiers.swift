import SwiftUI

/// 0.5pt 发丝分割线，用于去框化轻层级排版。
struct HairlineDivider: View {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(
                width: axis == .vertical ? 0.5 : nil,
                height: axis == .horizontal ? 0.5 : nil
            )
    }
}

/// 页面标题 + 可选副标题。
struct PageHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.inkSecondary)
            }
        }
    }
}

/// 克制的轻层级卡片外观：极轻底面抬升 + 0.5pt 发丝边 + 微弱环境投影。
struct CardBackground: ViewModifier {
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.03), radius: 2, y: 1)
    }
}

extension View {
    func card(padding: CGFloat = 18) -> some View {
        modifier(CardBackground(padding: padding))
    }

    /// 出现时淡入上移；主窗口每次打开、每次切到本页都会重播。开启“减弱动态效果”时直接显示。
    func appearAnimation(delay: Double = 0) -> some View {
        modifier(AppearAnimation(delay: delay))
    }

    /// 入场动画的触发点：首次出现时，以及 revealToken 变化时（打开主窗口、切到本页）。
    /// token 为 −1 表示“即将展示”：先瞬间复位到动画起点，等窗口出现后再播放，避免和窗口弹出抢帧。
    func onReveal(reset: @escaping () -> Void, reveal: @escaping () -> Void) -> some View {
        modifier(RevealTrigger(reset: reset, reveal: reveal))
    }
}

private struct RevealTokenKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// 0：页面未显示；−1：即将显示，先复位；正数：播放入场动画。
    var revealToken: Int {
        get { self[RevealTokenKey.self] }
        set { self[RevealTokenKey.self] = newValue }
    }
}

/// 不带动画地改状态（用于把动画复位到起点）。
@MainActor
func withoutAnimation(_ body: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, body)
}

private struct RevealTrigger: ViewModifier {
    let reset: () -> Void
    let reveal: () -> Void
    @Environment(\.revealToken) private var token

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard token != -1 else { return reset() }
                reveal()
            }
            .onChange(of: token) {
                if token == -1 {
                    reset()
                } else if token > 0 {
                    reset()
                    DispatchQueue.main.async { reveal() }
                }
            }
    }
}

private struct AppearAnimation: ViewModifier {
    let delay: Double
    @StateObject private var visible = ViewState(false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(visible.value || reduceMotion ? 1 : 0)
            .offset(y: visible.value || reduceMotion ? 0 : 6)
            .onReveal(
                reset: { withoutAnimation { visible.value = false } },
                reveal: {
                    guard !reduceMotion else { return }
                    withAnimation(.easeOut(duration: 0.26).delay(delay)) {
                        visible.value = true
                    }
                }
            )
    }
}
