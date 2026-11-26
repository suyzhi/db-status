import AppKit
import Foundation
import VolumeMonitorAudio
import VolumeMonitorCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController!
    private var monitor: MonitorController!
    private var mainWindowController: MainWindowController?
    private var calibrationWindowController: CalibrationWizardWindowController?
    private var archiveTimer: Timer?
    private var refreshTimer: Timer?

    private let audioMonitor = SystemAudioLevelMonitor()
    private let appAttribution = AppAudioAttributionMonitor()
    private let outputMonitor = OutputDeviceMonitor()
    private let preferences = AppPreferences.shared
    private let dataStore = LocalDataStore.shared
    private lazy var profileRepository = ProfileRepository(store: dataStore)
    private lazy var exposureService = ExposureService(store: dataStore, preferences: preferences)
    private lazy var weeklyStore = WeeklySummaryStore.shared
    private lazy var calibrationStore = CalibrationStore.shared

    /// 弹窗或主窗口打开时 10 Hz 刷新数字；平时只需更新菜单栏，1 Hz 足够。
    /// 声暴露由音频线程累计能量，刷新频率不影响积分精度。
    private static let activeRefreshInterval: TimeInterval = 0.1
    private static let backgroundRefreshInterval: TimeInterval = 1.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 任何窗口（含 SwiftUI 的 sheet）成为 key window 时都统一滚动条样式。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        outputMonitor.start()

        monitor = MonitorController(
            audioMonitor: audioMonitor,
            appAttribution: appAttribution,
            outputMonitor: outputMonitor,
            profiles: profileRepository,
            exposure: exposureService,
            preferences: preferences,
            calibrationStore: calibrationStore
        )

        let actions = PopoverActions(
            toggleMonitoring: { [weak self] in
                guard let self else { return }
                setMonitoringEnabled(!preferences.monitoringEnabled, forceRestart: !preferences.monitoringEnabled)
            },
            retry: { [weak self] in self?.setMonitoringEnabled(true, forceRestart: true) },
            quickSetup: { [weak self] in self?.showQuickSetup() },
            showWeekly: { [weak self] in self?.showMainWindow(.weekly) },
            showCalibration: { [weak self] in self?.showCalibration() },
            showSettings: { [weak self] in self?.showMainWindow(.general) },
            showOverview: { [weak self] in self?.showMainWindow(.overview) },
            showDevices: { [weak self] in self?.showMainWindow(.devices) },
            quit: { NSApplication.shared.terminate(nil) }
        )

        let env = ProcessInfo.processInfo.environment
        statusBarController = StatusBarController(
            contentView: PopoverView(model: monitor.model, actions: actions),
            keepOpenForDebug: env["VM_OPEN_POPOVER"] == "1",
            onRefreshBeforeShow: { [weak self] in self?.refreshData() },
            onPopoverWillShow: { [weak self] in
                guard let self else { return }
                monitor.reloadDailyStats()
                monitor.model.set(\.popoverShown, true)
                updateRefreshInterval()
            },
            onPopoverWillClose: { [weak self] in
                guard let self else { return }
                monitor.model.set(\.popoverShown, false)
                updateRefreshInterval()
            }
        )
        statusBarController.start()

        if preferences.monitoringEnabled {
            audioMonitor.start()
            appAttribution.start()
        }
        refreshData()
        setRefreshInterval(Self.backgroundRefreshInterval)

        // 已结束的周写入永久存档；分钟明细 8 周后裁剪，存档在此之前早已完成。
        weeklyStore.archiveCompletedWeeks()
        archiveTimer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.weeklyStore.archiveCompletedWeeks() }
        }

        scheduleLaunchBehavior(environment: env)
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        refreshTimer?.invalidate()
        archiveTimer?.invalidate()
        statusBarController?.stop()
        exposureService.flush()
        outputMonitor.stop()
        audioMonitor.stop()
        appAttribution.stop()
        calibrationWindowController?.stopCalibration()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        statusBarController?.showPopover()
        return true
    }

    // MARK: - 定时刷新

    private func setRefreshInterval(_ interval: TimeInterval) {
        guard refreshTimer?.timeInterval != interval else { return }
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshData() }
        }
        timer.tolerance = interval * 0.25
        // 注册到 .common 模式，确保在滚动、拖拽或菜单事件追踪期间实时读数与波形不会停顿。
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func updateRefreshInterval() {
        let needsFastRefresh = monitor.model.popoverShown || monitor.model.mainWindowShown
        setRefreshInterval(needsFastRefresh ? Self.activeRefreshInterval : Self.backgroundRefreshInterval)
    }

    private func refreshData() {
        monitor.refresh()
        statusBarController?.update(
            text: monitor.statusBarLevelText,
            color: monitor.statusBarLevelColor,
            displayMode: preferences.statusBarDisplayMode
        )
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        OverlayScrollers.apply(to: notification.object as? NSWindow)
    }

    // MARK: - 监测与窗口协调

    private func setMonitoringEnabled(_ enabled: Bool, forceRestart: Bool = false) {
        preferences.monitoringEnabled = enabled
        if enabled {
            exposureService.requestNotificationAuthorization()
            if forceRestart { audioMonitor.stop() }
            audioMonitor.start()
            appAttribution.start()
        } else {
            audioMonitor.stop()
            appAttribution.stop()
        }
        refreshData()
    }

    private func showMainWindow(_ tab: MainTab) {
        statusBarController.closePopoverImmediately()
        makeMainWindowControllerIfNeeded()
        mainWindowController?.show(tab: tab)
    }

    private func makeMainWindowControllerIfNeeded() {
        guard mainWindowController == nil else { return }
        let settings = SettingsViewModel(
            outputMonitor: outputMonitor,
            profiles: profileRepository,
            preferences: preferences,
            calibrationStore: calibrationStore,
            dataStore: dataStore,
            onMonitoringChanged: { [weak self] enabled in
                self?.setMonitoringEnabled(enabled)
            }
        )
        mainWindowController = MainWindowController(
            live: monitor.model,
            settings: settings,
            profiles: profileRepository,
            calibrationStore: calibrationStore,
            outputMonitor: outputMonitor,
            dataStore: dataStore,
            weeklyStore: weeklyStore,
            onShowCalibration: { [weak self] in self?.showCalibration() },
            onWillShow: { [weak self] in self?.monitor.reloadDailyStats() },
            onVisibilityChanged: { [weak self] visible in
                guard let self else { return }
                monitor.model.set(\.mainWindowShown, visible)
                updateRefreshInterval()
            }
        )
    }

    /// 主窗口第一次创建要加载 SwiftUI 分栏、Charts 等框架并汇总数据，现做会卡近一秒半。
    /// 启动几秒后趁空闲提前建好（不显示），之后打开只剩几十毫秒。
    private func prewarmMainWindow() {
        guard mainWindowController == nil else { return }
        let start = CFAbsoluteTimeGetCurrent()
        makeMainWindowControllerIfNeeded()
        mainWindowController?.prewarm {
            AppDiagnostics.log(String(
                format: "main window prewarmed in %.0f ms",
                (CFAbsoluteTimeGetCurrent() - start) * 1000
            ))
        }
    }

    private func showQuickSetup() {
        showMainWindow(.devices)
        mainWindowController?.settings.showQuickSetup = true
    }

    private func showCalibration() {
        if calibrationWindowController == nil {
            calibrationWindowController = CalibrationWizardWindowController(
                outputMonitor: outputMonitor,
                profiles: profileRepository,
                calibrationStore: calibrationStore,
                dataStore: dataStore,
                onSaved: { [weak self] in
                    self?.refreshData()
                    self?.mainWindowController?.settings.revision += 1
                }
            )
        }
        calibrationWindowController?.showWindow(nil)
        calibrationWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func scheduleLaunchBehavior(environment env: [String: String]) {
        // 默认只在用户点击菜单栏图标时弹出，避免启动/自启时打扰。
        // VM_OPEN_POPOVER=1 / VM_OPEN_MAIN=... / VM_OPEN_CALIBRATION=1 供调试/验证用。
        if env["VM_OPEN_POPOVER"] == "1" {
            statusBarController.presentPopoverWhenReady()
        }
        if env["VM_OPEN_MAIN"] == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.prewarmMainWindow()
            }
        }
        if env["VM_OPEN_CALIBRATION"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showCalibration()
            }
        }
        if let raw = env["VM_OPEN_MAIN"], let tab = MainTab(rawValue: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showMainWindow(tab)
            }
        }
    }
}
