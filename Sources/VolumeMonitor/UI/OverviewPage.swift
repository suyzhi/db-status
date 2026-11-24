import Combine
import SwiftUI

@MainActor
final class OverviewModel: ObservableObject {
    @Published private(set) var week: WeeklySummary
    @Published private(set) var annotations: [ExposureAnnotation] = []

    init() {
        week = WeeklySummaryStore.shared.currentWeek()
    }

    func reload() {
        let newWeek = WeeklySummaryStore.shared.currentWeek()
        if newWeek != week { week = newWeek }
        let newAnnotations = Array(LocalDataStore.shared.annotations.suffix(3).reversed())
        if newAnnotations != annotations { annotations = newAnnotations }
    }

    /// 本周各 App 占比（从大到小，最多 4 个），以及未识别部分。
    var appShares: [(name: String, fraction: Double, unknown: Bool)] {
        guard week.energy > 0 else { return [] }
        var items = week.appEnergy
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { (name: AppNames.displayName(for: $0.key), fraction: $0.value / week.energy, unknown: false) }
        let unknown = week.unattributedEnergy / week.energy
        if unknown >= 0.01 { items.append((name: "未识别", fraction: unknown, unknown: true)) }
        return items
    }
}

struct OverviewPage: View {
    @ObservedObject var live: LiveMonitorModel
    @ObservedObject var overview: OverviewModel
    @StateObject private var selectedDayIndex = ViewState<Int?>(nil)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(
                    title: "概览",
                    subtitle: "\(live.mode.displayName) · \(Int(live.mode.baselineDBA)) dBA × 40 小时 = 100%"
                )
                .appearAnimation()

                unifiedMonitoringSurface
                    .appearAnimation(delay: 0.03)

                HStack(alignment: .top, spacing: 16) {
                    petalSurface
                        .appearAnimation(delay: 0.07)
                    sourcesAndMarkersSurface
                        .frame(width: 280)
                        .appearAnimation(delay: 0.1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 92)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 顶部融合主监测区（替代三张零碎小卡片）

    private var unifiedMonitoringSurface: some View {
        HStack(alignment: .top, spacing: 20) {
            // 左侧：实时大数字 + 30s 曲线 + 49 刻度精密标尺
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("现在 · \(live.deviceName)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    Spacer()
                    Text(monitoringMeta)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                }

                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(live.displayLevel.map { "\(Int($0.rounded()))" } ?? "--")
                                .font(.system(size: 50, weight: .semibold).monospacedDigit())
                                .foregroundStyle(live.displayLevel == nil ? .tertiary : .primary)
                                .contentTransition(.numericText(value: live.displayLevel ?? 0))
                                .animation(.easeOut(duration: 0.15), value: live.displayLevel.map { Int($0.rounded()) })
                            Text("dBA")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                        HStack(spacing: 6) {
                            Circle()
                                .fill(live.isActive ? (live.zone?.color ?? Theme.safe) : Theme.inkTertiary)
                                .frame(width: 6, height: 6)
                            if let zone = live.zone {
                                Text(zone.label)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(zone.color)
                                    .animation(.easeInOut(duration: 0.25), value: zone)
                            } else {
                                Text(live.stateText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.inkSecondary)
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    Sparkline(
                        samples: live.samples,
                        paused: !live.mainWindowShown,
                        showThresholdLabel: true
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .padding(.top, 2)
                }

                LevelMeter(
                    level: live.level,
                    peakLevel: live.peakLevel,
                    showPointer: true
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HairlineDivider(axis: .vertical)

            // 右侧：7 天累计暴露 + 今日统计
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("过去 7 天暴露")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.inkSecondary)
                        Spacer()
                        Text(live.doseStatus)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.inkTertiary)
                    }
                    Text(Formatters.percent(live.doseFraction * 100))
                        .font(.system(size: 32, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText(value: live.doseFraction))
                    ProgressTrack(
                        fraction: live.doseFraction,
                        height: 3,
                        color: Theme.doseColor(for: live.doseFraction)
                    )
                }

                Spacer(minLength: 14)
                HairlineDivider()
                Spacer(minLength: 14)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("今天")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.inkSecondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(String(format: "%.1f", live.todaySeconds / 3_600))
                                .font(.system(size: 28, weight: .semibold).monospacedDigit())
                                .contentTransition(.numericText(value: live.todaySeconds))
                            Text("小时")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(live.todayLevel.map { String(format: "平均 %.1f dBA", $0) } ?? "暂无记录")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.inkSecondary)
                        if let todayDose = live.days.last?.dosePercent(mode: live.mode) {
                            Text("当日 \(Formatters.percent(todayDose, digits: 1))")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(Theme.inkTertiary)
                        }
                    }
                }
            }
            .frame(width: 248, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card(padding: 20)
    }

    private var monitoringMeta: String {
        let shortSubtitle: String
        if let separator = live.subtitle.range(of: " · ") {
            shortSubtitle = String(live.subtitle[separator.upperBound...])
        } else {
            shortSubtitle = live.subtitle
        }
        var parts: [String] = []
        if !shortSubtitle.isEmpty { parts.append(shortSubtitle) }
        if let volume = live.volumePercent { parts.append("\(volume)%") }
        return parts.isEmpty ? live.stateText : parts.joined(separator: " · ")
    }

    // MARK: - 极简几何 7 天花瓣图

    private var petalSurface: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("最近 7 天")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if let detail = selectedDayDetail {
                    Text(detail)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
            }
            if live.days.isEmpty {
                Text("暂无记录")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.inkTertiary)
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                PetalChart(
                    days: live.days,
                    mode: live.mode,
                    selectedIndex: selectedDayIndex.value,
                    onSelectIndex: { selectedDayIndex.value = $0 }
                )
                .frame(height: 280)
                HStack {
                    Text("花瓣长度对应收听时长 · 悬停或点击日期查看")
                    Spacer()
                    if let first = live.days.first, let last = live.days.last {
                        Text("\(Formatters.monthDay(first.day)) – \(Formatters.monthDay(last.day))")
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.inkTertiary)
            }
        }
        .card(padding: 20)
    }

    private var selectedDayDetail: String? {
        guard !live.days.isEmpty else { return nil }
        let idx: Int
        if let chosen = selectedDayIndex.value, live.days.indices.contains(chosen) {
            idx = chosen
        } else {
            idx = live.days.count - 1
        }
        let day = live.days[idx]
        let isToday = idx == live.days.count - 1
        let dayLabel = isToday ? "今天" : "周\(Formatters.weekday(day.day))"
        var parts = [
            "\(dayLabel)（\(Formatters.monthDay(day.day))）",
            Formatters.shortHours(day.seconds)
        ]
        if let avg = day.equivalentLevelDBA {
            parts.append(String(format: "均 %.1f dBA", avg))
        }
        parts.append(Formatters.percent(day.dosePercent(mode: live.mode), digits: 1))
        return parts.joined(separator: " · ")
    }

    // MARK: - 右下合并面板（本周来源 + 0.5pt 分割线 + 数据标记）

    private var sourcesAndMarkersSurface: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .firstTextBaseline) {
                    Text("本周来源")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if overview.week.listeningSeconds > 0 {
                        Text(Formatters.hours(overview.week.listeningSeconds))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.inkTertiary)
                    }
                }
                if overview.appShares.isEmpty {
                    Text("本周暂无记录")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkTertiary)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(overview.appShares.enumerated()), id: \.offset) { index, item in
                            let opacity = item.unknown ? 0.16 : max(0.32, 1.0 - Double(index) * 0.18)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.name)
                                        .foregroundStyle(item.unknown ? Theme.inkTertiary : .primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(Formatters.percent(item.fraction * 100, digits: 0))
                                        .monospacedDigit()
                                        .foregroundStyle(item.unknown ? Theme.inkTertiary : Theme.inkSecondary)
                                }
                                .font(.system(size: 11.5))
                                ProgressTrack(
                                    fraction: item.fraction,
                                    height: 3,
                                    color: Theme.ink.opacity(opacity)
                                )
                            }
                        }
                    }
                }
            }

            HairlineDivider()
                .padding(.vertical, 16)

            VStack(alignment: .leading, spacing: 10) {
                Text("数据标记")
                    .font(.system(size: 13, weight: .semibold))
                if overview.annotations.isEmpty {
                    Text("校准与口径变化记录于此")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkTertiary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(overview.annotations) { annotation in
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(Theme.inkSecondary)
                                    .frame(width: 4.5, height: 4.5)
                                    .padding(.top, 5)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(Formatters.monthDay(annotation.date)) · \(annotation.title)")
                                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.primary)
                                    Text(annotation.detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.inkTertiary)
                                        .lineLimit(3)
                                }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .card(padding: 20)
    }
}
