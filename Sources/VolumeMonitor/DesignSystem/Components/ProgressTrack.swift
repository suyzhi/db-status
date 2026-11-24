import SwiftUI

/// 极细进度条；默认 3pt，出现时从 0 平滑长到目标值。
struct ProgressTrack: View {
    let fraction: Double
    var height: CGFloat = 3
    var color: Color = Theme.ink
    @StateObject private var shown = ViewState(0.0)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(color)
                    .frame(width: shown.value > 0 ? max(height, proxy.size.width * min(max(shown.value, 0), 1)) : 0)
            }
        }
        .frame(height: height)
        .onReveal(
            reset: { withoutAnimation { shown.value = 0 } },
            reveal: { update(animated: !reduceMotion) }
        )
        .onChange(of: fraction) { update(animated: !reduceMotion) }
    }

    private func update(animated: Bool) {
        if animated {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.88)) { shown.value = fraction }
        } else {
            shown.value = fraction
        }
    }
}
