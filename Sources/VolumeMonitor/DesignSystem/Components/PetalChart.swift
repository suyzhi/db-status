import SwiftUI
import VolumeMonitorCore

/// 极简几何花瓣图：纯中性灰阶圆胶囊花瓣 + 今日单色焦点 + 极细同心参考环。
/// 悬停或点击任意花瓣/星期标签可切换中心读数与外部详情。
struct PetalChart: View {
    let days: [DailyExposureStat]
    var mode: ExposureMode
    var selectedIndex: Int?
    var onSelectIndex: ((Int) -> Void)? = nil
    @StateObject private var bloomed = ViewState(false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeIndex: Int {
        guard !days.isEmpty else { return 0 }
        if let selectedIndex, days.indices.contains(selectedIndex) { return selectedIndex }
        return days.count - 1
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outerRadius = min(size.width, size.height) * 0.5 - 30
            let innerRadius: CGFloat = 26
            let maxPetal = max(outerRadius - innerRadius, 36)
            let longestSeconds = max(days.map(\.seconds).max() ?? 0, 3_600)
            let longestHours = longestSeconds / 3_600
            let outerRingHours = max(1, Int(ceil(longestHours * 0.88)))
            let innerRingHours = max(1, outerRingHours / 2)

            ZStack {
                // 背景同心参考环与极细辐射轴
                Canvas { graphics, _ in
                    let ringFactors: [(CGFloat, String, Bool)] = [
                        (CGFloat(Double(innerRingHours) / longestHours), "\(innerRingHours)h", true),
                        (CGFloat(Double(outerRingHours) / longestHours), "\(outerRingHours)h", false)
                    ]
                    for (factor, label, dashed) in ringFactors where factor > 0.15 && factor <= 1.05 {
                        let r = innerRadius + factor * maxPetal
                        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                        graphics.stroke(
                            Path(ellipseIn: rect),
                            with: .color(Theme.hairline),
                            style: StrokeStyle(lineWidth: 0.75, dash: dashed ? [2, 3] : [])
                        )
                        let txt = Text(label)
                            .font(.system(size: 8.5).monospacedDigit())
                            .foregroundStyle(Theme.inkTertiary)
                        graphics.draw(
                            graphics.resolve(txt),
                            at: CGPoint(x: center.x + 4, y: center.y - r + 5),
                            anchor: .leading
                        )
                    }

                    // 7 条极细辐射轴
                    for index in days.indices {
                        let angle = (-90.0 + Double(index) * 360.0 / Double(max(days.count, 1))) * .pi / 180
                        var axis = Path()
                        axis.move(to: center)
                        axis.addLine(to: CGPoint(
                            x: center.x + (innerRadius + maxPetal + 6) * cos(angle),
                            y: center.y + (innerRadius + maxPetal + 6) * sin(angle)
                        ))
                        graphics.stroke(axis, with: .color(Theme.hairline.opacity(0.65)), lineWidth: 0.5)
                    }
                }

                // 7 片极简圆胶囊花瓣
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    let isToday = index == days.count - 1
                    let isSelected = index == activeIndex
                    let angleDeg = -90.0 + Double(index) * 360.0 / Double(max(days.count, 1))
                    let angleRad = angleDeg * .pi / 180
                    let petalGap: CGFloat = 4
                    let startRadius = innerRadius + petalGap
                    let thickness: CGFloat = isToday ? 17 : 15.5
                    let scaledLength = CGFloat(day.seconds / longestSeconds) * (maxPetal - 6) - petalGap
                    let targetLength = max(thickness, scaledLength)
                    let length = bloomed.value ? targetLength : 6

                    let fill: Color = isToday
                        ? Theme.ink.opacity(0.90)
                        : (isSelected ? Theme.ink.opacity(0.30) : Theme.petal)
                    let stroke: Color = isToday
                        ? Theme.ink
                        : (isSelected ? Theme.ink.opacity(0.52) : Theme.ink.opacity(0.14))

                    CapsulePetal(innerRadius: startRadius, length: length, thickness: thickness)
                        .fill(fill)
                        .overlay(
                            CapsulePetal(innerRadius: startRadius, length: length, thickness: thickness)
                                .strokeBorder(stroke, lineWidth: 0.75)
                        )
                        .rotationEffect(.degrees(angleDeg))
                        .position(center)
                        .contentShape(
                            CapsulePetal(innerRadius: startRadius, length: max(targetLength, 24), thickness: 20)
                                .rotation(.degrees(angleDeg))
                        )
                        .onTapGesture { onSelectIndex?(index) }
                        .onHover { hovering in
                            if hovering { onSelectIndex?(index) }
                        }
                        .animation(
                            .spring(response: 0.55, dampingFraction: 0.78).delay(Double(index) * 0.05),
                            value: bloomed.value
                        )

                    // 外圈干净的单行星期标签
                    let labelRadius = innerRadius + maxPetal + 20
                    Text(isToday ? "今天" : "周\(Formatters.weekday(day.day))")
                        .font(.system(size: 11, weight: isToday || isSelected ? .semibold : .regular))
                        .foregroundStyle(isToday || isSelected ? Theme.ink : Theme.inkSecondary)
                        .fixedSize()
                        .position(
                            x: center.x + labelRadius * cos(angleRad),
                            y: center.y + labelRadius * sin(angleRad)
                        )
                        .opacity(bloomed.value ? 1 : 0)
                        .animation(.easeOut(duration: 0.35).delay(0.18 + Double(index) * 0.04), value: bloomed.value)
                        .onTapGesture { onSelectIndex?(index) }
                        .onHover { hovering in
                            if hovering { onSelectIndex?(index) }
                        }
                }

                // 中心焦点读数圆盘
                if days.indices.contains(activeIndex) {
                    let active = days[activeIndex]
                    ZStack {
                        Circle()
                            .fill(Theme.card)
                            .overlay(Circle().strokeBorder(Theme.cardStroke, lineWidth: 0.75))
                        VStack(spacing: 1) {
                            Text(Formatters.shortHours(active.seconds))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.ink)
                            Text(Formatters.percent(active.dosePercent(mode: mode), digits: 1))
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    .frame(width: innerRadius * 2, height: innerRadius * 2)
                    .position(center)
                    .scaleEffect(bloomed.value ? 1 : 0.7)
                    .animation(.spring(response: 0.45, dampingFraction: 0.72), value: bloomed.value)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.map {
            "\(Formatters.monthDay($0.day)) \(Formatters.hours($0.seconds))"
        }.joined(separator: "，"))
        .onReveal(
            reset: { withoutAnimation { bloomed.value = false } },
            reveal: {
                if reduceMotion {
                    withoutAnimation { bloomed.value = true }
                } else {
                    DispatchQueue.main.async { bloomed.value = true }
                }
            }
        )
    }
}

/// 从中心向右水平延伸的圆胶囊花瓣，配合 rotationEffect 围绕圆心排布。
struct CapsulePetal: InsettableShape {
    var innerRadius: CGFloat
    var length: CGFloat
    var thickness: CGFloat
    var insetAmount: CGFloat = 0

    var animatableData: CGFloat {
        get { length }
        set { length = newValue }
    }

    func inset(by amount: CGFloat) -> CapsulePetal {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rawWidth = max(length, 2)
        let rawHeight = max(thickness, 2)
        let capsuleRect = CGRect(
            x: cx + innerRadius,
            y: cy - rawHeight / 2,
            width: rawWidth,
            height: rawHeight
        ).insetBy(dx: insetAmount, dy: insetAmount)
        guard capsuleRect.width > 0, capsuleRect.height > 0 else { return Path() }
        let radius = min(capsuleRect.width, capsuleRect.height) / 2
        return Path(roundedRect: capsuleRect, cornerRadius: radius, style: .circular)
    }
}
