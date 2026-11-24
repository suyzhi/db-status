import SwiftUI

/// 40~100 dBA 的 49 刻度精密发丝标尺，带顶部微游标指针与衰减峰值刻度。
struct LevelMeter: View {
    let level: Double?
    var peakLevel: Double? = nil
    var showPointer: Bool = true

    private static let range = LevelZone.meterRange
    private static let tickCount = 49 // 每 1.25 dBA 一格

    private static func fraction(_ value: Double) -> Double {
        (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound)
            / (range.upperBound - range.lowerBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Canvas { graphics, size in
                let padX: CGFloat = 1
                let usableW = max(size.width - padX * 2, 1)
                let topOffset: CGFloat = showPointer ? 7 : 1
                let tickBottom = size.height - 1
                let maxTickH = max(tickBottom - topOffset, 6)

                let liveFrac = level.map(Self.fraction)
                let peakFrac = peakLevel.map(Self.fraction)
                let peakIndex = peakFrac.map { Int(($0 * Double(Self.tickCount - 1)).rounded()) }

                // 顶部微型游标指针
                if showPointer, let level, let liveFrac {
                    let px = padX + usableW * liveFrac
                    var tri = Path()
                    tri.move(to: CGPoint(x: px, y: 6.0))
                    tri.addLine(to: CGPoint(x: px - 3.5, y: 0.5))
                    tri.addLine(to: CGPoint(x: px + 3.5, y: 0.5))
                    tri.closeSubpath()
                    let zone = LevelZone(dBA: level)
                    let pointerColor = zone == .safe ? Theme.ink : zone.color
                    graphics.fill(tri, with: .color(pointerColor))
                }

                // 49 根发丝刻度线
                for index in 0..<Self.tickCount {
                    let frac = Double(index) / Double(Self.tickCount - 1)
                    let db = Self.range.lowerBound + frac * (Self.range.upperBound - Self.range.lowerBound)
                    let x = padX + usableW * frac
                    let isMajor = index == 0 || index == 16 || index == 32 || index == 36 || index == 48
                    let isMid = index % 4 == 0
                    let tickH = isMajor ? maxTickH : (isMid ? maxTickH * 0.74 : maxTickH * 0.58)
                    let yTop = showPointer
                        ? topOffset + (maxTickH - tickH)
                        : (size.height - tickH) / 2
                    let tickW: CGFloat = isMajor ? 1.8 : 1.35

                    let lit = liveFrac.map { frac <= $0 + 0.008 } ?? false
                    let isPeak = peakIndex == index && (peakFrac ?? 0) > (liveFrac ?? 0) + 0.015

                    let color: Color
                    if lit {
                        if db > LevelZone.loudThreshold {
                            color = Theme.loud
                        } else if db > LevelZone.cautionThreshold {
                            color = Theme.caution
                        } else {
                            color = Theme.ink
                        }
                    } else if isPeak {
                        color = Theme.ink.opacity(0.62)
                    } else if index == 32 {
                        color = Theme.caution.opacity(0.75)
                    } else if index == 36 {
                        color = Theme.loud.opacity(0.75)
                    } else {
                        color = Theme.tickUnlit
                    }

                    let rect = CGRect(x: x - tickW / 2, y: yTop, width: tickW, height: tickH)
                    graphics.fill(Path(roundedRect: rect, cornerRadius: 0.7), with: .color(color))
                }
            }
            .frame(height: showPointer ? 26 : 19)

            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Text("40")
                    Text("60")
                        .position(x: width * Self.fraction(60), y: 6)
                    Text("80")
                        .foregroundStyle(Theme.caution)
                        .position(x: width * Self.fraction(80), y: 6)
                    Text("85")
                        .foregroundStyle(Theme.loud)
                        .position(x: width * Self.fraction(85) + 4, y: 6)
                    Text("100")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(height: 13)
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.inkSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.map { "当前 \(Int($0.rounded())) dBA，\(LevelZone(dBA: $0).label)" } ?? "当前无声级")
    }
}

/// 最近 30 秒的细腻平滑声级曲线，带 80 dBA 虚线基线与极淡底面积过渡。
struct Sparkline: View {
    let samples: [LevelSample]
    var window: TimeInterval = 30
    var range: ClosedRange<Double> = 42...98
    var paused = false
    var showThresholdLabel = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused || samples.isEmpty)) { context in
            Canvas { graphics, size in
                let now = context.date
                let rightReserve: CGFloat = showThresholdLabel ? 19 : 2
                let drawW = max(size.width - rightReserve, 1)

                func yPos(_ db: Double) -> CGFloat {
                    let clamped = min(max(db, range.lowerBound), range.upperBound)
                    let ratio = (clamped - range.lowerBound) / (range.upperBound - range.lowerBound)
                    return size.height - 3 - CGFloat(ratio) * max(size.height - 6, 1)
                }

                // 80 dBA 细虚线参考基线
                let y80 = (yPos(LevelZone.cautionThreshold)).rounded() + 0.5
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y80))
                rule.addLine(to: CGPoint(x: drawW, y: y80))
                graphics.stroke(
                    rule,
                    with: .color(Theme.inkSecondary.opacity(0.42)),
                    style: StrokeStyle(lineWidth: 0.9, dash: [2.5, 3])
                )

                if showThresholdLabel {
                    let label = Text("80")
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                    graphics.draw(
                        graphics.resolve(label),
                        at: CGPoint(x: size.width - 1, y: y80),
                        anchor: .trailing
                    )
                }

                // 分段收集有效点（遇到静音断点自动断开）
                var segments: [[CGPoint]] = []
                var current: [CGPoint] = []
                var latestLevel: Double?
                for sample in samples {
                    let age = now.timeIntervalSince(sample.date)
                    guard age <= window else { continue }
                    let x = drawW * CGFloat(1 - age / window)
                    guard let level = sample.level else {
                        if !current.isEmpty {
                            segments.append(current)
                            current = []
                        }
                        continue
                    }
                    latestLevel = level
                    current.append(CGPoint(x: x, y: yPos(level)))
                }
                if !current.isEmpty { segments.append(current) }
                guard !segments.isEmpty else { return }

                let zone = latestLevel.map(LevelZone.init(dBA:)) ?? .safe
                let strokeColor = zone == .safe ? Theme.ink : zone.color
                let washTopOpacity: Double = zone == .safe ? 0.14 : 0.20

                for pts in segments {
                    guard let first = pts.first, let last = pts.last else { continue }
                    var line = Path()
                    line.move(to: first)
                    if pts.count == 2 {
                        line.addLine(to: last)
                    } else if pts.count > 2 {
                        for idx in 1..<pts.count {
                            let prev = pts[idx - 1]
                            let cur = pts[idx]
                            let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                            line.addQuadCurve(to: mid, control: prev)
                        }
                        line.addLine(to: last)
                    }

                    // 极淡底面积过渡
                    if pts.count >= 2 {
                        var area = line
                        area.addLine(to: CGPoint(x: last.x, y: size.height))
                        area.addLine(to: CGPoint(x: first.x, y: size.height))
                        area.closeSubpath()
                        graphics.fill(
                            area,
                            with: .linearGradient(
                                Gradient(colors: [strokeColor.opacity(washTopOpacity), strokeColor.opacity(0)]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: size.height)
                            )
                        )
                    }

                    graphics.stroke(
                        line,
                        with: .color(strokeColor),
                        style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
                    )
                }

                // 实时末端微点
                if let tip = segments.last?.last {
                    let dot = CGRect(x: tip.x - 2.3, y: tip.y - 2.3, width: 4.6, height: 4.6)
                    graphics.fill(Path(ellipseIn: dot), with: .color(strokeColor))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct LevelSample: Equatable {
    let date: Date
    let level: Double?
}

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

/// 极简几何花瓣图：纯中性灰阶水滴几何 + 今日单色焦点 + 极细同心参考环。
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

                // 7 片雕塑感水滴几何花瓣
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    let isToday = index == days.count - 1
                    let isSelected = index == activeIndex
                    let angleDeg = -90.0 + Double(index) * 360.0 / Double(max(days.count, 1))
                    let angleRad = angleDeg * .pi / 180
                    let targetLength = max(16, CGFloat(day.seconds / longestSeconds) * (maxPetal - 6))
                    let length = bloomed.value ? targetLength : 4

                    let fill: Color = isToday
                        ? Theme.ink.opacity(0.90)
                        : (isSelected ? Theme.ink.opacity(0.30) : Theme.petal)
                    let stroke: Color = isToday
                        ? Theme.ink
                        : (isSelected ? Theme.ink.opacity(0.52) : Theme.ink.opacity(0.14))

                    TeardropPetal(innerRadius: innerRadius - 2, length: length, tipWidth: isToday ? 11.5 : 10.5)
                        .fill(fill)
                        .overlay(
                            TeardropPetal(innerRadius: innerRadius - 2, length: length, tipWidth: isToday ? 11.5 : 10.5)
                                .stroke(stroke, lineWidth: 0.75)
                        )
                        .rotationEffect(.degrees(angleDeg))
                        .position(center)
                        .contentShape(
                            TeardropPetal(innerRadius: innerRadius - 2, length: max(targetLength, 26), tipWidth: 14)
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

/// 从中心向右水平延伸的水滴形几何花瓣，配合 rotationEffect 围绕圆心排布。
private struct TeardropPetal: Shape {
    var innerRadius: CGFloat
    var length: CGFloat
    var tipWidth: CGFloat

    var animatableData: CGFloat {
        get { length }
        set { length = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let x0 = cx + innerRadius
        let xEnd = x0 + max(length, 2)
        let baseHalf: CGFloat = 3.0
        var path = Path()
        path.move(to: CGPoint(x: x0, y: cy - baseHalf))
        path.addCurve(
            to: CGPoint(x: xEnd, y: cy),
            control1: CGPoint(x: x0 + length * 0.42, y: cy - tipWidth),
            control2: CGPoint(x: x0 + length * 0.84, y: cy - tipWidth * 0.92)
        )
        path.addCurve(
            to: CGPoint(x: x0, y: cy + baseHalf),
            control1: CGPoint(x: x0 + length * 0.84, y: cy + tipWidth * 0.92),
            control2: CGPoint(x: x0 + length * 0.42, y: cy + tipWidth)
        )
        path.closeSubpath()
        return path
    }
}

/// EM258 实测频响极细单色小曲线（对数频率轴，带 0 dB 虚线参考）。
struct FrequencyResponseThumbnail: View {
    let points: [FrequencyCalibrationPoint]

    var body: some View {
        let sorted = points.filter { $0.frequencyHz > 0 }.sorted { $0.frequencyHz < $1.frequencyHz }
        VStack(alignment: .leading, spacing: 3) {
            Canvas { graphics, size in
                guard sorted.count >= 2 else { return }
                let padX: CGFloat = 4
                let padY: CGFloat = 6
                let plotW = max(size.width - padX * 2, 1)
                let plotH = max(size.height - padY * 2, 1)

                let minLog = log10(min(sorted.first?.frequencyHz ?? 63, 63))
                let maxLog = log10(max(sorted.last?.frequencyHz ?? 8_000, 8_000))
                let logSpan = max(maxLog - minLog, 0.1)

                let maxAbsDB = max(12.0, sorted.map { abs($0.relativeDB) }.max() ?? 12.0) * 1.15
                func xFor(_ hz: Double) -> CGFloat {
                    padX + CGFloat((log10(hz) - minLog) / logSpan) * plotW
                }
                func yFor(_ db: Double) -> CGFloat {
                    let norm = (db + maxAbsDB) / (maxAbsDB * 2)
                    return padY + CGFloat(1 - norm) * plotH
                }

                // 0 dB 虚线基准
                let y0 = yFor(0).rounded() + 0.5
                var zeroLine = Path()
                zeroLine.move(to: CGPoint(x: padX, y: y0))
                zeroLine.addLine(to: CGPoint(x: size.width - padX, y: y0))
                graphics.stroke(zeroLine, with: .color(Theme.hairline), style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))

                // 参考频点细竖线（250 Hz, 1 kHz, 4 kHz）
                for refHz in [250.0, 1_000.0, 4_000.0] {
                    let rx = xFor(refHz)
                    guard rx > padX + 4, rx < size.width - padX - 4 else { continue }
                    var vline = Path()
                    vline.move(to: CGPoint(x: rx, y: padY))
                    vline.addLine(to: CGPoint(x: rx, y: size.height - padY))
                    graphics.stroke(vline, with: .color(Theme.hairline.opacity(0.65)), lineWidth: 0.5)
                }

                // 实测频响平滑曲线
                let coords = sorted.map { CGPoint(x: xFor($0.frequencyHz), y: yFor($0.relativeDB)) }
                var curve = Path()
                if let first = coords.first {
                    curve.move(to: first)
                    for idx in 1..<coords.count {
                        let prev = coords[idx - 1]
                        let cur = coords[idx]
                        let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                        curve.addQuadCurve(to: mid, control: prev)
                    }
                    if let last = coords.last { curve.addLine(to: last) }
                }
                graphics.stroke(
                    curve,
                    with: .color(Theme.ink),
                    style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                )

                for pt in coords {
                    let r = CGRect(x: pt.x - 1.6, y: pt.y - 1.6, width: 3.2, height: 3.2)
                    graphics.fill(Path(ellipseIn: r), with: .color(Theme.ink))
                }
            }
            .frame(height: 52)

            HStack {
                Text(Self.freqLabel(sorted.first?.frequencyHz ?? 63))
                Spacer()
                Text("1 kHz")
                Spacer()
                Text(Self.freqLabel(sorted.last?.frequencyHz ?? 8_000))
            }
            .font(.system(size: 8.5).monospacedDigit())
            .foregroundStyle(Theme.inkTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("EM258 实测频响曲线，共 \(sorted.count) 个频点")
    }

    private static func freqLabel(_ hz: Double) -> String {
        hz >= 1_000
            ? String(format: "%g kHz", (hz / 1_000 * 10).rounded() / 10)
            : "\(Int(hz.rounded())) Hz"
    }
}
