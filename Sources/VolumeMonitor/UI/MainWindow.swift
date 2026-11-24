import AppKit
import Combine
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case overview, weekly, devices, general

    var id: String { rawValue }

    var index: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    var title: String {
        switch self {
        case .overview: "概览"
        case .weekly: "每周小结"
        case .devices: "设备与校准"
        case .general: "通用"
        }
    }

    var shortTitle: String {
        switch self {
        case .overview: "概览"
        case .weekly: "周报"
        case .devices: "设备"
        case .general: "通用"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .weekly: "chart.bar.xaxis"
        case .devices: "headphones"
        case .general: "slider.horizontal.3"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .overview: "1"
        case .weekly: "2"
        case .devices: "3"
        case .general: "4"
        }
    }
}

@MainActor
final class MainWindowState: ObservableObject {
    @Published var tab: MainTab = .overview
    /// 切换方向：+1 向右推进，-1 向左回退，驱动页面的光学焦段滑移方向。
    @Published var transitionDirection: CGFloat = 1
    /// 每次打开窗口加一，让当前页重播入场动画。
    @Published var revealToken = 1
    /// 窗口正在弹出：当前页先停在动画起点，等窗口出现后再播放。
    @Published var revealPending = false

    func select(_ next: MainTab, haptic: Bool = true) {
        guard next != tab else { return }
        transitionDirection = next.index > tab.index ? 1 : -1
        tab = next
        if haptic {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    func step(_ delta: Int) {
        let all = MainTab.allCases
        let nextIndex = min(max(tab.index + delta, 0), all.count - 1)
        select(all[nextIndex], haptic: true)
    }

    func token(for tab: MainTab) -> Int {
        guard tab == self.tab else { return 0 }
        return revealPending ? -1 : revealToken
    }
}

/// 主窗口：移除呆板的系统左侧栏，改为全画幅画布 + 底部悬浮磁吸调频切换器。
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
        onShowCalibration: @escaping () -> Void,
        onWillShow: @escaping () -> Void,
        onVisibilityChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.live = live
        self.settings = settings
        self.onWillShow = onWillShow
        self.onVisibilityChanged = onVisibilityChanged
        weekly = WeeklySummaryViewModel(profiles: profiles)
        devices = DevicesModel(profiles: profiles, calibrationStore: calibrationStore, outputMonitor: outputMonitor)
        overview = OverviewModel()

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
                    .fill(dotColor)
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

    private var dotColor: Color {
        guard live.isActive else { return Theme.inkTertiary }
        return live.zone?.color ?? Theme.safe
    }
}

/// 底部悬浮「磁吸声学调频切页仪」：
/// 支持点击、横向拖拽调频（带触控板物理阻尼顿感）、以及悬停滚轮拨频三种交互。
private struct AcousticTunerDock: View {
    let activeTab: MainTab
    let onSelect: (MainTab) -> Void
    let onStep: (Int) -> Void
    let onScrubChanged: (CGFloat) -> Void

    @StateObject private var hoveredTab = ViewState<MainTab?>(nil)
    @StateObject private var dragPosition = ViewState<CGFloat?>(nil)
    @StateObject private var dragStartIndex = ViewState<Int?>(nil)
    @StateObject private var lastHapticIndex = ViewState<Int?>(nil)

    private static let tabs = MainTab.allCases
    private static let slotWidth: CGFloat = 92
    private static let horizontalInset: CGFloat = 6
    private static let tickCount = 37

    private var totalTrackWidth: CGFloat {
        Self.slotWidth * CGFloat(Self.tabs.count)
    }

    /// 连续的指示器位置（0 ... tabs.count - 1），拖拽时跟手连续移动，松手磁吸到位。
    private var continuousPosition: CGFloat {
        dragPosition.value ?? CGFloat(activeTab.index)
    }

    var body: some View {
        VStack(spacing: 5) {
            // 上层：4 个调频站点 + 磁吸高对比滑块
            ZStack(alignment: .leading) {
                // 磁吸滑块（拖拽时微弱压扁拉伸）
                let isDragging = dragPosition.value != nil
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Theme.ink)
                    .frame(width: Self.slotWidth - 4, height: 32)
                    .scaleEffect(x: isDragging ? 1.04 : 1.0, y: isDragging ? 0.94 : 1.0)
                    .offset(x: continuousPosition * Self.slotWidth + 2)
                    .animation(
                        isDragging ? .interactiveSpring(response: 0.14, dampingFraction: 0.85)
                                   : .spring(response: 0.38, dampingFraction: 0.72),
                        value: continuousPosition
                    )

                HStack(spacing: 0) {
                    ForEach(Self.tabs) { tab in
                        let isSelected = activeTab == tab && dragPosition.value == nil
                        let isUnderThumb = Int(continuousPosition.rounded()) == tab.index
                        let isHovered = hoveredTab.value == tab
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11.5, weight: isUnderThumb ? .semibold : .regular))
                                .scaleEffect(isHovered && !isUnderThumb ? 1.12 : 1.0)
                            Text(tab.shortTitle)
                                .font(.system(size: 12, weight: isUnderThumb ? .semibold : .medium))
                        }
                        .foregroundStyle(isUnderThumb ? invertedInk : (isHovered ? .primary : Theme.inkSecondary))
                        .frame(width: Self.slotWidth, height: 32)
                        .offset(y: isHovered && !isSelected ? -1.0 : 0)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            hoveredTab.value = hovering ? tab : (hoveredTab.value == tab ? nil : hoveredTab.value)
                        }
                        .onTapGesture {
                            onSelect(tab)
                        }
                        .animation(.easeOut(duration: 0.14), value: isHovered)
                    }
                }
            }
            .frame(width: totalTrackWidth, height: 32)

            // 下沿：37 根发丝微刻度标尺 + 随滑块移动的微型调频指针
            Canvas { graphics, size in
                let pad: CGFloat = Self.slotWidth * 0.5
                let usableW = max(size.width - pad * 2, 1)
                let norm = continuousPosition / CGFloat(max(Self.tabs.count - 1, 1))
                let needleX = pad + norm * usableW

                for index in 0..<Self.tickCount {
                    let frac = CGFloat(index) / CGFloat(Self.tickCount - 1)
                    let x = pad + frac * usableW
                    let isStation = index % 12 == 0
                    let dist = abs(x - needleX)
                    let nearNeedle = dist < 14
                    let h: CGFloat = isStation ? 6.5 : (nearNeedle ? 5.2 : 3.5)
                    let w: CGFloat = isStation ? 1.3 : 1.0
                    let color: Color
                    if dist < 4 {
                        color = Theme.ink
                    } else if nearNeedle {
                        color = Theme.ink.opacity(0.55)
                    } else if isStation {
                        color = Theme.inkSecondary.opacity(0.75)
                    } else {
                        color = Theme.tickUnlit
                    }
                    let rect = CGRect(x: x - w / 2, y: size.height - h, width: w, height: h)
                    graphics.fill(Path(roundedRect: rect, cornerRadius: 0.5), with: .color(color))
                }
            }
            .frame(width: totalTrackWidth, height: 7)
            .allowsHitTesting(false)
        }
        .padding(.horizontal, Self.horizontalInset)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .background(Theme.popoverBackdrop, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 16, y: 6)
        .shadow(color: Color.black.opacity(0.06), radius: 3, y: 1)
        .overlay(ScrollWheelDetentView(onStep: onStep))
        .gesture(scrubGesture)
        .help("点击、左右拖动或滚动滚轮切换页面（⌘1–⌘4）")
    }

    private var invertedInk: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? NSColor(hex: 0x141416) : NSColor(hex: 0xFFFFFF)
        })
    }

    /// 横向拖拽调频手势：越界带物理橡皮筋阻力，每经过一个频道触发一次触控板顿感点击。
    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start = dragStartIndex.value ?? activeTab.index
                if dragStartIndex.value == nil {
                    dragStartIndex.value = start
                    lastHapticIndex.value = start
                }
                let raw = CGFloat(start) + value.translation.width / Self.slotWidth
                let maxIdx = CGFloat(Self.tabs.count - 1)
                let clamped: CGFloat
                if raw < 0 {
                    clamped = raw * 0.22
                } else if raw > maxIdx {
                    clamped = maxIdx + (raw - maxIdx) * 0.22
                } else {
                    clamped = raw
                }
                dragPosition.value = clamped
                onScrubChanged((clamped - CGFloat(activeTab.index)) * Self.slotWidth)

                let snapped = min(max(Int(clamped.rounded()), 0), Self.tabs.count - 1)
                if snapped != lastHapticIndex.value {
                    lastHapticIndex.value = snapped
                    onSelect(Self.tabs[snapped])
                }
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) {
                    dragPosition.value = nil
                    onScrubChanged(0)
                }
                dragStartIndex.value = nil
                lastHapticIndex.value = nil
            }
    }
}

/// 捕获悬停在调频仪上的滚轮 / 触控板滑动，按顿感步进切页（不干扰页面正常滚动）。
private struct ScrollWheelDetentView: NSViewRepresentable {
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> WheelCatcherNSView {
        let view = WheelCatcherNSView()
        view.onStep = onStep
        return view
    }

    func updateNSView(_ nsView: WheelCatcherNSView, context: Context) {
        nsView.onStep = onStep
    }

    static func dismantleNSView(_ nsView: WheelCatcherNSView, coordinator: ()) {
        nsView.removeMonitor()
    }

    final class WheelCatcherNSView: NSView {
        var onStep: ((Int) -> Void)?
        private var accumulated: CGFloat = 0
        private var lastTrigger = Date.distantPast
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? {
            // 不拦截点击与拖拽手势，只通过局部事件监视接收悬停滚轮。
            nil
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { removeMonitor() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let pt = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(pt) else { return event }
                let primaryDelta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                    ? -event.scrollingDeltaX
                    : -event.scrollingDeltaY
                self.accumulated += primaryDelta
                let now = Date()
                if abs(self.accumulated) >= 24, now.timeIntervalSince(self.lastTrigger) >= 0.22 {
                    let dir = self.accumulated > 0 ? 1 : -1
                    self.accumulated = 0
                    self.lastTrigger = now
                    self.onStep?(dir)
                }
                if event.phase == .ended || event.phase == .cancelled {
                    self.accumulated = 0
                }
                return nil
            }
        }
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

/// 页面标题 + 可选副标题。
struct PageHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.inkSecondary)
            }
        }
    }
}
