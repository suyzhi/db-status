import SwiftUI

/// 每一步顶部的图标 + 标题 + 说明。
struct CalibrationStepHeader: View {
    let systemImage: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 一组测量点的进度胶囊（已测 / 正在测 / 未测）。
struct CalibrationPointChips: View {
    let labels: [String]
    let done: Int
    let active: Bool
    var skipped: Set<String> = []

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                let isDone = index < done && !skipped.contains(label)
                let isCurrent = active && index == done
                Text(label)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(isDone ? Color.white : (skipped.contains(label) ? Color.secondary : Color.primary))
                    .background(
                        isDone ? Theme.safe : (isCurrent ? Theme.accent.opacity(0.25) : Theme.track),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(isCurrent ? Theme.accent : .clear, lineWidth: 1.5))
                    .scaleEffect(isCurrent ? 1.06 : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: done)
            }
        }
    }
}

struct CalibrationCheckRow: View {
    let text: String
    var ok = true

    var body: some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(ok ? Theme.safe : Theme.caution)
    }
}

/// 麦克风实时电平（−80~0 dBFS），峰值用细线标出。
struct CalibrationMicLevelBar: View {
    let rms: Double
    let peak: Double

    private func fraction(_ value: Double) -> Double {
        min(max((value + 80) / 80, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(LinearGradient(
                        colors: [Theme.safe, Theme.safe, Theme.caution, Theme.loud],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(width: proxy.size.width * fraction(rms))
                    .opacity(rms > -80 ? 1 : 0)
                    .animation(.linear(duration: 0.1), value: rms)
                Rectangle()
                    .fill(Color.primary.opacity(0.7))
                    .frame(width: 2, height: 14)
                    .offset(x: proxy.size.width * fraction(peak) - 1)
                    .animation(.easeOut(duration: 0.2), value: peak)
            }
        }
        .frame(height: 10)
        .accessibilityLabel(String(format: "麦克风电平 %.0f dBFS", rms))
    }
}

struct CalibrationSavedBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Theme.safe)
                .symbolEffect(.bounce, value: message)
            VStack(alignment: .leading, spacing: 2) {
                Text("校准已保存").font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .card()
        .fixedSize(horizontal: false, vertical: true)
        .transition(.scale(scale: 0.95).combined(with: .opacity))
    }
}
