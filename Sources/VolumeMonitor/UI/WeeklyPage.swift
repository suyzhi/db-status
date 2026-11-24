import AppKit
import Charts
import Combine
import SwiftUI

@MainActor
final class WeeklySummaryViewModel: ObservableObject {
    @Published private(set) var current: WeeklySummary
    @Published private(set) var archived: [WeeklySummary] = []
    @Published private(set) var mode: ExposureMode
    @Published private(set) var annotations: [ExposureAnnotation] = []

    private let store: WeeklySummaryStore
    private let preferences: AppPreferences
    private let profiles: ProfileRepository

    init(
        store: WeeklySummaryStore = .shared,
        preferences: AppPreferences = .shared,
        profiles: ProfileRepository
    ) {
        self.store = store
        self.preferences = preferences
        self.profiles = profiles
        current = store.currentWeek()
        mode = preferences.exposureMode
        reload()
    }

    /// 归档在启动时和每小时做一次；这里只读存档和本周实时数据，打开页面不卡。
    func reload() {
        let newCurrent = store.currentWeek()
        if newCurrent != current { current = newCurrent }
        let newArchived = Array(store.archivedWeeks.reversed())
        if newArchived != archived { archived = newArchived }
        if preferences.exposureMode != mode { mode = preferences.exposureMode }
        let newAnnotations = LocalDataStore.shared.annotations
        if newAnnotations != annotations { annotations = newAnnotations }
    }

    var chartWeeks: [WeeklySummary] {
        Array((archived.reversed() + [current]).suffix(26))
    }

    func annotations(in week: WeeklySummary) -> [ExposureAnnotation] {
        let end = week.weekStart.addingTimeInterval(7 * 24 * 60 * 60)
        return annotations.filter { $0.date >= week.weekStart && $0.date < end }
    }

    func deviceName(_ uid: String) -> String {
        profiles.profile(for: uid)?.name ?? uid
    }
}

struct WeeklySummaryView: View {
    @ObservedObject var viewModel: WeeklySummaryViewModel
    @StateObject private var grown = ViewState(false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(
                    title: "每周小结",
                    subtitle: "\(viewModel.mode.displayName) · \(Int(viewModel.mode.baselineDBA)) dBA × 40 小时 = 100% · 永久保留"
                )
                .appearAnimation()

                trendSurface
                    .appearAnimation(delay: 0.04)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                    WeekCard(week: viewModel.current, inProgress: true, viewModel: viewModel)
                        .appearAnimation(delay: 0.06)
                    ForEach(Array(viewModel.archived.enumerated()), id: \.element.id) { index, week in
                        WeekCard(week: week, inProgress: false, viewModel: viewModel)
                            .appearAnimation(delay: 0.06 + 0.03 * Double(min(index + 1, 3)))
                    }
                }

                if viewModel.archived.isEmpty {
                    Text("第一周结束后，历史小结会记录在这里。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkTertiary)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 92)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
        .onReveal(
            reset: { withoutAnimation { grown.value = false } },
            reveal: {
                guard !reduceMotion else { return withoutAnimation { grown.value = true } }
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: 0.42)) { grown.value = true }
                }
            }
        )
    }

    private var trendSurface: some View {
        let weeks = viewModel.chartWeeks
        let peak = weeks.map { $0.dosePercent(mode: viewModel.mode) }.max() ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("每周暴露趋势")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("最近 \(weeks.count) 周\(peak >= 50 ? " · 虚线为 100% 参考上限" : "")")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.inkTertiary)
            }

            Chart {
                ForEach(weeks) { week in
                    let dose = week.dosePercent(mode: viewModel.mode)
                    let isCurrent = week.id == viewModel.current.id
                    BarMark(
                        x: .value("周", week.weekStart, unit: .weekOfYear),
                        y: .value("暴露 %", dose)
                    )
                    .foregroundStyle(barColor(dose: dose, isCurrent: isCurrent))
                    .cornerRadius(3)
                }
                if peak >= 50 {
                    RuleMark(y: .value("上限", 100))
                        .foregroundStyle(Theme.loud.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [3, 3]))
                }
            }
            .chartYScale(domain: 0...max(peak * 1.18, 1))
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Theme.hairline)
                    AxisValueLabel()
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(Theme.inkTertiary)
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel()
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(Theme.inkTertiary)
                }
            }
            .environment(\.calendar, WeeklySummaryBuilder.calendar)
            .frame(height: 152)
            .mask(alignment: .bottom) {
                Rectangle().frame(height: grown.value ? nil : 0)
            }
        }
        .card(padding: 20)
    }

    private func barColor(dose: Double, isCurrent: Bool) -> Color {
        if dose >= 100 { return Theme.loud }
        if dose >= 80 { return Theme.caution }
        return isCurrent ? Theme.ink : Theme.ink.opacity(0.22)
    }
}

private struct WeekCard: View {
    let week: WeeklySummary
    let inProgress: Bool
    @ObservedObject var viewModel: WeeklySummaryViewModel

    private static let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    var body: some View {
        let dose = week.dosePercent(mode: viewModel.mode)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(dateRange)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    if inProgress {
                        Text("进行中")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.inkTertiary)
                    }
                }
                Spacer()
                Text(String(format: "%.1f%%", dose))
                    .font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.doseColor(for: dose / 100))
            }

            ProgressTrack(
                fraction: dose / 100,
                height: 2.5,
                color: Theme.doseColor(for: dose / 100)
            )

            if week.listeningSeconds <= 0 {
                Text("暂无可信声暴露记录")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.inkTertiary)
            } else {
                // 三联等宽数字行（去嵌套框）
                HStack(spacing: 12) {
                    metricCell(label: "收听", value: Self.shortHours(week.listeningSeconds))
                    metricCell(
                        label: "平均",
                        value: week.equivalentLevelDBA.map { String(format: "%.1f dBA", $0) } ?? "--"
                    )
                    metricCell(
                        label: "峰值",
                        value: week.maxLAF.map { String(format: "%.0f dBA", $0) } ?? "--"
                    )
                }

                HairlineDivider()

                VStack(alignment: .leading, spacing: 4) {
                    if let loudest = week.loudestDay {
                        Text(String(
                            format: "最响 · %@ · %.1f dBA · %@",
                            Self.weekdays[loudest.index],
                            loudest.levelDBA ?? 0,
                            Self.shortHours(loudest.seconds)
                        ))
                        .lineLimit(1)
                    }
                    if !appLine.isEmpty {
                        Text("来源 · \(appLine)")
                            .lineLimit(1)
                    }
                    if significantDevices.count > 1 {
                        Text("设备 · \(deviceLine)")
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
            }

            let notes = viewModel.annotations(in: week)
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(notes) { annotation in
                        Text("◆ \(Formatters.monthDay(annotation.date)) \(annotation.title)：\(annotation.detail)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 18)
    }

    private func metricCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.inkTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dateRange: String {
        let end = week.weekStart.addingTimeInterval(6 * 24 * 60 * 60)
        return "\(Formatters.monthDay(week.weekStart)) – \(Formatters.monthDay(end))"
    }

    private var appLine: String {
        guard week.energy > 0 else { return "" }
        var items = week.appEnergy
            .sorted { $0.value > $1.value }
            .prefix(3)
            .map { "\(AppNames.displayName(for: $0.key)) \(Self.percent($0.value / week.energy))" }
        let unknown = week.unattributedEnergy / week.energy
        if unknown >= 0.01 {
            items.append("未识别 \(Self.percent(unknown))")
        }
        return items.joined(separator: " · ")
    }

    private var significantDevices: [(key: String, value: Double)] {
        guard week.energy > 0 else { return [] }
        return week.deviceEnergy
            .filter { $0.value / week.energy >= 0.01 }
            .sorted { $0.value > $1.value }
    }

    private var deviceLine: String {
        significantDevices
            .map { "\(viewModel.deviceName($0.key)) \(Self.percent($0.value / week.energy))" }
            .joined(separator: " · ")
    }

    private static func shortHours(_ seconds: Double) -> String {
        seconds >= 3_600
            ? String(format: "%.1fh", seconds / 3_600)
            : String(format: "%.0f 分钟", seconds / 60)
    }

    private static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", fraction * 100)
    }
}
