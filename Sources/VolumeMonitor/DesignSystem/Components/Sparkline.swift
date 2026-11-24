import SwiftUI

struct LevelSample: Equatable {
    let date: Date
    let level: Double?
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
