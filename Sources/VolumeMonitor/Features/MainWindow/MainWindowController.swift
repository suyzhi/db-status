import AppKit
import SwiftUI
import VolumeMonitorAudio
import VolumeMonitorCore

/// 主窗口：全画幅画布 + 底部悬浮磁吸调频切换器。
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    let state = MainWindowState()
    let settings: SettingsViewModel
    let weekly: WeeklySummaryViewModel
    let devices: DevicesModel
    let overview: OverviewModel
    private let live: LiveMonitorModel
    private let onWillShow: () -> Void
    private let onVisibilityChanged: (Bool) -> Void

    init(
        live: LiveMonitorModel,
        settings: SettingsViewModel,
        profiles: ProfileRepository,
        calibrationStore: CalibrationStore,
        outputMonitor: OutputDeviceMonitor,
        dataStore: LocalDataStore = .shared,
        weeklyStore: WeeklySummaryStore = .shared,
        onShowCalibration: @escaping () -> Void,
        onWillShow: @escaping () -> Void,
        onVisibilityChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.live = live
        self.settings = settings
        self.onWillShow = onWillShow
        self.onVisibilityChanged = onVisibilityChanged
        weekly = WeeklySummaryViewModel(store: weeklyStore, dataStore: dataStore, profiles: profiles)
        devices = DevicesModel(profiles: profiles, calibrationStore: calibrationStore, outputMonitor: outputMonitor)
        overview = OverviewModel(weeklyStore: weeklyStore, dataStore: dataStore)

        let root = MainWindowView(
            state: state,
            settings: settings,
            live: live,
            weekly: weekly,
            devices: devices,
            overview: overview,
            onShowCalibration: onShowCalibration
        )
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = "音量监测"
        window.titleVisibility = .hidden
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 900, height: 680))
        window.contentMinSize = NSSize(width: 780, height: 580)
        window.setFrameAutosaveName("VolumeMonitorMainWindow")
        if window.frame.origin == .zero { window.center() }
        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        state.revealPending = true
        onVisibilityChanged(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func prewarm(completion: @escaping () -> Void = {}) {
        reloadData()
        guard let window else { return completion() }
        window.alphaValue = 0
        window.orderBack(nil)
        let tabs: [MainTab] = [.weekly, .devices, .general, .overview]
        func step(_ index: Int) {
            guard index < tabs.count else {
                window.orderOut(nil)
                window.alphaValue = 1
                state.revealPending = true
                return completion()
            }
            state.tab = tabs[index]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                step(index + 1)
            }
        }
        step(0)
    }

    func show(tab: MainTab) {
        if window?.isVisible != true { state.revealPending = true }
        if state.tab != tab {
            state.transitionDirection = tab.index > state.tab.index ? 1 : -1
            state.tab = tab
        }
        window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            reloadData()
            state.revealToken += 1
            state.revealPending = false
            onVisibilityChanged(true)
        }
    }

    private func reloadData() {
        onWillShow()
        settings.reloadCurrentDevice()
        weekly.reload()
        devices.reload()
        overview.reload()
    }
}

struct MainWindowView: View {
    @ObservedObject var state: MainWindowState
    @ObservedObject var settings: SettingsViewModel
    // 根视图不订阅 live，避免实时刷新引起整窗重算。
    let live: LiveMonitorModel
    let weekly: WeeklySummaryViewModel
    let devices: DevicesModel
    let overview: OverviewModel
    let onShowCalibration: () -> Void

    @StateObject private var scrubOffset = ViewState<CGFloat>(0)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topChromeBar
                ZStack {
                    page(for: state.tab)
                        .id(state.tab)
                        .environment(\.revealToken, state.token(for: state.tab))
                        .offset(x: reduceMotion ? 0 : -scrubOffset.value * 0.22)
                        .blur(radius: reduceMotion ? 0 : min(abs(scrubOffset.value) * 0.045, 3.2))
                        .transition(pageTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(
                    reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.8),
                    value: state.tab
                )
            }

            // 底部悬浮消息条（浮在调频仪上方）
            if !settings.message.isEmpty {
                MessageBanner(text: settings.message) { settings.message = "" }
                    .padding(.bottom, 86)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // 底部悬浮磁吸调频切页仪
            AcousticTunerDock(
                activeTab: state.tab,
                onSelect: { state.select($0) },
                onStep: { state.step($0) },
                onScrubChanged: { scrubOffset.value = $0 }
            )
            .padding(.bottom, 16)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: settings.message)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.windowBackground)
        .ignoresSafeArea(.container, edges: .top)
        .background(keyboardShortcuts)
        .sheet(isPresented: $settings.showQuickSetup) {
            QuickSetupWizardView(
                viewModel: QuickSetupWizardViewModel(
                    outputMonitor: settings.outputMonitor,
                    profiles: settings.profiles
                ),
                onSaved: {
                    settings.showQuickSetup = false
                    settings.revision += 1
                    settings.reloadCurrentDevice()
                },
                onCancel: { settings.showQuickSetup = false }
            )
        }
        .sheet(isPresented: $settings.showEditor) {
            ProfileEditorSheet(settings: settings)
        }
        .onChange(of: settings.revision) {
            devices.reload()
            overview.reload()
        }
    }

    private var topChromeBar: some View {
        HStack(spacing: 12) {
            // 留出左上角红黄绿窗口按钮空间
            Color.clear.frame(width: 68, height: 1)
            Text("音量监测")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
            Spacer()
            TitlebarLiveCapsule(live: live) {
                state.select(.overview)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    /// 光学焦段顿感切换：方向性位移 + 微缩 + 高斯失焦再清晰定焦，与实时数字的模糊顿感呼应。
    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let dir = state.transitionDirection
        return .asymmetric(
            insertion: .modifier(
                active: OpticalDetentModifier(offsetX: dir * 46, scale: 0.968, blur: 8, opacity: 0),
                identity: OpticalDetentModifier(offsetX: 0, scale: 1, blur: 0, opacity: 1)
            ),
            removal: .modifier(
                active: OpticalDetentModifier(offsetX: -dir * 42, scale: 0.972, blur: 6, opacity: 0),
                identity: OpticalDetentModifier(offsetX: 0, scale: 1, blur: 0, opacity: 1)
            )
        )
    }

    @ViewBuilder private func page(for tab: MainTab) -> some View {
        switch tab {
        case .overview:
            OverviewPage(live: live, overview: overview)
        case .weekly:
            WeeklySummaryView(viewModel: weekly)
        case .devices:
            DevicesPage(settings: settings, devices: devices, onShowCalibration: onShowCalibration)
        case .general:
            GeneralPage(settings: settings)
        }
    }

    /// 支持 ⌘1~⌘4 与 ⌘[ / ⌘] 快捷切页。
    private var keyboardShortcuts: some View {
        ZStack {
            ForEach(MainTab.allCases) { tab in
                Button("") { state.select(tab) }
                    .keyboardShortcut(tab.shortcutKey, modifiers: .command)
            }
            Button("") { state.step(-1) }
                .keyboardShortcut("[", modifiers: .command)
            Button("") { state.step(1) }
                .keyboardShortcut("]", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private struct OpticalDetentModifier: ViewModifier {
    let offsetX: CGFloat
    let scale: CGFloat
    let blur: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(x: offsetX)
            .scaleEffect(scale)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

/// 顶栏右侧独立订阅的轻量实时声压胶囊，点击直达概览页。
private struct TitlebarLiveCapsule: View {
    @ObservedObject var live: LiveMonitorModel
    let onTap: () -> Void
    @StateObject private var hovering = ViewState(false)

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Circle()
                    .fill(live.statusDotColor)
                    .frame(width: 6, height: 6)
                    .symbolEffect(.pulse, options: .repeating, isActive: live.mainWindowShown && live.isActive && live.level != nil)
                Text(live.displayLevel.map { "\(Int($0.rounded())) dBA" } ?? "--")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(live.displayLevel == nil ? Theme.inkTertiary : .primary)
                    .contentTransition(.numericText(value: live.displayLevel ?? 0))
                    .animation(.easeOut(duration: 0.15), value: live.displayLevel.map { Int($0.rounded()) })
                Text("·")
                    .foregroundStyle(Theme.inkTertiary)
                Text(live.deviceName)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: 160, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                hovering.value ? Theme.hoverFill : Theme.badgeFill.opacity(0.65),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(Theme.cardStroke, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
        .help("点击返回概览")
    }
}

/// 页面底部的操作结果提示，几秒后自动消失。
private struct MessageBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isProblem ? Theme.loud : Theme.safe)
            Text(text)
                .font(.callout)
                .lineLimit(3)
            Spacer(minLength: 8)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .frame(maxWidth: 560)
        .task(id: text) {
            try? await Task.sleep(for: .seconds(isProblem ? 8 : 4))
            onDismiss()
        }
    }

    private var isProblem: Bool {
        ["失败", "无效", "错误", "请输入", "请记录", "不能", "无法"].contains { text.contains($0) }
    }
}
