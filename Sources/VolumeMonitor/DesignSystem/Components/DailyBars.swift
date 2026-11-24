import SwiftUI
import VolumeMonitorCore

/// 极简 7 日细柱图；支持悬停回调以在同行内静默显示当日明细。
struct DailyBars: View {
    let days: [DailyExposureStat]
    var mode: ExposureMode
    var height: CGFloat = 38
    var barWidth: CGFloat = 4.5
    var onHoverDay: ((DailyExposureStat?) -> Void)? = nil
    @StateObject private var grown = ViewState(false)
    @StateObject private var hoveredIndex = ViewState<Int?>(nil)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let maxValue = max(days.map(\.energy).max() ?? 0, .leastNonzeroMagnitude)
        let maxBarHeight = max(height - 15, 8)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                let isToday = index == days.count - 1
                let isHovered = hoveredIndex.value == index
                let barColor: Color = isToday
                    ? Theme.ink
                    : (isHovered ? Theme.ink.opacity(0.68) : Theme.ink.opacity(0.34))
                VStack(spacing: 4) {
                    Capsule()
                        .fill(barColor)
                        .frame(
                            width: barWidth,
                            height: max(4, (grown.value ? day.energy / maxValue : 0) * maxBarHeight)
                        )
                        .animation(
                            .spring(response: 0.45, dampingFraction: 0.84).delay(Double(index) * 0.03),
                            value: grown.value
                        )
                    Text(isToday ? "今" : Formatters.weekday(day.day))
                        .font(.system(size: 10, weight: isToday ? .semibold : .medium))
                        .foregroundStyle(isToday || isHovered ? Theme.ink : Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering in
                    hoveredIndex.value = hovering ? index : (hoveredIndex.value == index ? nil : hoveredIndex.value)
                    onHoverDay?(hovering ? day : nil)
                }
                .help("\(Formatters.monthDay(day.day))：\(Formatters.hours(day.seconds))，暴露 \(Formatters.percent(day.dosePercent(mode: mode), digits: 2))")
            }
        }
        .frame(height: height, alignment: .bottom)
        .onReveal(
            reset: { withoutAnimation { grown.value = false } },
            reveal: {
                if reduceMotion {
                    withoutAnimation { grown.value = true }
                } else {
                    DispatchQueue.main.async { grown.value = true }
                }
            }
        )
    }
}
