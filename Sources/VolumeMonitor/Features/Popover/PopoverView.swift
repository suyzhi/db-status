import SwiftUI
import VolumeMonitorCore

/// 弹窗里各按钮触发的动作，由 AppDelegate 提供。
struct PopoverActions {
    var toggleMonitoring: () -> Void
    var retry: () -> Void
    var quickSetup: () -> Void
    var showWeekly: () -> Void
    var showCalibration: () -> Void
    var showSettings: () -> Void
    var showOverview: () -> Void
    var showDevices: () -> Void
    var quit: () -> Void
}

/// 菜单栏弹窗（变体 2 紧致视窗）：去框化 0.5pt 发丝层级，保留 1 秒 LAeq,1s 数字顿感与模糊过渡。
struct PopoverView: View {
    @ObservedObject var model: LiveMonitorModel
    let actions: PopoverActions
    @StateObject private var hoveredDay = ViewState<DailyExposureStat?>(nil)
    @StateObject private var showingMoreMenu = ViewState(false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)

            HairlineDivider()
                .padding(.horizontal, 16)

            acousticSection
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

            HairlineDivider()
                .padding(.horizontal, 16)

            doseSection
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

            footerBar
        }
        .frame(width: 332)
        .background(Theme.popoverBackdrop)
        .overlay {
            if showingMoreMenu.value {
                PopoverMoreMenuOverlay(
                    actions: actions,
                    onDismiss: dismissMoreMenu,
                    onSelectAction: selectMoreMenuAction
                )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing))
                    )
            }
        }
        .onChange(of: model.popoverShown) {
            if !model.popoverShown && showingMoreMenu.value {
                withoutAnimation { showingMoreMenu.value = false }
            }
        }
    }

    private func toggleMoreMenu() {
        if reduceMotion {
            showingMoreMenu.value.toggle()
        } else {
            withAnimation(.easeOut(duration: 0.14)) {
                showingMoreMenu.value.toggle()
            }
        }
    }

    private func dismissMoreMenu() {
        guard showingMoreMenu.value else { return }
        if reduceMotion {
            showingMoreMenu.value = false
        } else {
            withAnimation(.easeOut(duration: 0.12)) {
                showingMoreMenu.value = false
            }
        }
    }

    private func selectMoreMenuAction(_ action: () -> Void) {
        withoutAnimation { showingMoreMenu.value = false }
        action()
    }

    // MARK: - 顶部设备栏

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.statusDotColor)
                    .frame(width: 6, height: 6)
                    .symbolEffect(.pulse, options: .repeating, isActive: model.popoverShown && model.isActive && model.level != nil)
                Text(model.deviceName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(model.statusMetadata)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
    }

    // MARK: - 实时声压区（左大数字 + 右 30s 曲线，下接 49 刻度精密标尺）

    private var acousticSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(model.displayLevel.map { "\(Int($0.rounded()))" } ?? "--")
                            .font(.system(size: 52, weight: .semibold).monospacedDigit())
                            .foregroundStyle(model.displayLevel == nil ? .tertiary : .primary)
                            .contentTransition(.numericText(value: model.displayLevel ?? 0))
                            .animation(.easeOut(duration: 0.15), value: model.displayLevel.map { Int($0.rounded()) })
                        Text("dBA")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    HStack(spacing: 5) {
                        if let zone = model.zone {
                            Text(zone.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(zone.color)
                                .animation(.easeInOut(duration: 0.25), value: zone)
                        } else {
                            Text(model.stateText)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                        Text("·")
                            .foregroundStyle(Theme.inkTertiary)
                        Text("今 \(Formatters.shortHours(model.todaySeconds))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.inkSecondary)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                Sparkline(
                    samples: model.samples,
                    paused: !model.popoverShown,
                    showThresholdLabel: true
                )
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .padding(.top, 2)
            }

            LevelMeter(
                level: model.level,
                showPointer: true,
                paused: !model.popoverShown
            )

            if let notice = model.notice {
                noticeRow(notice)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let warning = model.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.caution)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.notice)
        .animation(.easeInOut(duration: 0.22), value: model.warning)
    }

    private func noticeRow(_ notice: LiveMonitorModel.Notice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(notice.text)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let action = notice.action {
                Button(actionTitle(action)) { perform(action) }
                    .controlSize(.small)
            }
        }
        .padding(.top, 2)
    }

    private func actionTitle(_ action: LiveMonitorModel.NoticeAction) -> String {
        switch action {
        case .quickSetup: "快速设置…"
        case .retry: "重试"
        case .resume: "继续监测"
        }
    }

    private func perform(_ action: LiveMonitorModel.NoticeAction) {
        switch action {
        case .quickSetup: actions.quickSetup()
        case .retry: actions.retry()
        case .resume: actions.toggleMonitoring()
        }
    }

    // MARK: - 过去 7 天双列暴露条

    private var doseSection: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("过去 7 天")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.inkSecondary)
                Text(Formatters.percent(model.doseFraction * 100))
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText(value: model.doseFraction))
                    .animation(.snappy, value: Int(model.doseFraction * 1_000))
                    .padding(.top, 2)
                Spacer(minLength: 8)
                VStack(alignment: .leading, spacing: 5) {
                    ProgressTrack(
                        fraction: model.doseFraction,
                        height: 4,
                        color: Theme.doseColor(for: model.doseFraction)
                    )
                    Text(doseFootnote)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 114, alignment: .leading)

            HairlineDivider(axis: .vertical)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(todayAverageText)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                    Spacer()
                    Text(model.doseStatus)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                }
                if model.days.isEmpty {
                    Text("暂无 7 日记录")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .center)
                } else {
                    DailyBars(
                        days: model.days,
                        mode: model.mode,
                        height: 40,
                        barWidth: 5.5,
                        onHoverDay: { hoveredDay.value = $0 }
                    )
                }
            }
            .frame(maxWidth: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var todayAverageText: String {
        if let level = model.todayLevel {
            return String(format: "均 %.1f dBA", level)
        }
        return "今日暂无"
    }

    private var doseFootnote: String {
        if let day = hoveredDay.value {
            let isToday = Calendar.current.isDateInToday(day.day)
            let name = isToday ? "今天" : "周\(Formatters.weekday(day.day))"
            return "\(name) · \(Formatters.shortHours(day.seconds)) (\(Formatters.percent(day.dosePercent(mode: model.mode), digits: 1)))"
        }
        return "\(model.mode.displayName) \(Int(model.mode.baselineDBA)) dBA"
    }

    // MARK: - 原生极简底栏

    private var footerBar: some View {
        VStack(spacing: 0) {
            HairlineDivider()
            HStack(spacing: 2) {
                PopoverFooterTextButton(
                    title: model.monitoringEnabled ? "暂停" : "继续",
                    systemName: model.monitoringEnabled ? "pause.fill" : "play.fill",
                    action: actions.toggleMonitoring
                )
                Spacer(minLength: 4)
                PopoverFooterIconButton(systemName: "chart.bar.xaxis", label: "每周小结", action: actions.showWeekly)
                PopoverFooterIconButton(systemName: "waveform.path.ecg", label: "校准", action: actions.showCalibration)
                PopoverFooterIconButton(systemName: "slider.horizontal.3", label: "设置", action: actions.showSettings)
                HairlineDivider(axis: .vertical)
                    .frame(height: 14)
                    .padding(.horizontal, 4)
                PopoverFooterTextButton(title: "主窗口", systemName: nil, action: actions.showOverview)
                PopoverFooterMoreButton(isOpen: showingMoreMenu.value, action: toggleMoreMenu)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.footerTint)
        }
    }
}
