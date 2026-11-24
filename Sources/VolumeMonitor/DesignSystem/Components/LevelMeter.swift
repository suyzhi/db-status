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
