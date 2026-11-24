import SwiftUI
import VolumeMonitorCore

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
