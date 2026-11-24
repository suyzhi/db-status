import AppKit
import Foundation
import SwiftUI
import VolumeMonitorAudio
import VolumeMonitorCore

/// 菜单栏宿主状态（macOS 26 Tahoe 起由系统按 bundle id 管理；宿主拒绝时按钮窗口会保持
/// 22pt/零尺寸、且不产生任何带内容的图标）。App 侧只做探测与提示，无法直接修复。
@MainActor
enum MenuBarHostStatus {
    static var unhosted = false
}

/// 负责 NSStatusItem 生命周期、NSPopover 弹出/收起与菜单栏宿主状态探测。
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var hostCheckTimer: Timer?
    private var lastStatusBarText = ""
    private var lastStatusBarColorKey = ""

    private let onRefreshBeforeShow: () -> Void
    private let onPopoverWillShow: () -> Void
    private let onPopoverWillClose: () -> Void

    init(
        contentView: some View,
        keepOpenForDebug: Bool,
        onRefreshBeforeShow: @escaping () -> Void,
        onPopoverWillShow: @escaping () -> Void,
        onPopoverWillClose: @escaping () -> Void
    ) {
        self.onRefreshBeforeShow = onRefreshBeforeShow
        self.onPopoverWillShow = onPopoverWillShow
        self.onPopoverWillClose = onPopoverWillClose
        super.init()

        let popoverContent = NSHostingController(rootView: contentView)
        popoverContent.sizingOptions = [.preferredContentSize]
        popover.contentViewController = popoverContent
        // VM_OPEN_POPOVER=1 时保持弹出，便于截图验证；正常使用仍是 transient。
        popover.behavior = keepOpenForDebug ? .applicationDefined : .transient
        popover.animates = true
        popover.delegate = self
    }

    func start() {
        installStatusItem()
        // macOS 26+ 的宿主异常时，按钮窗口始终是 22pt 高（正常为 30/33pt）且无内容，
        // 说明系统侧没有把该 bundle id 的菜单栏项目放上栏。启动后探测一次，之后定时复检。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            Task { @MainActor in self?.checkMenuBarHost() }
        }
        hostCheckTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkMenuBarHost() }
        }
    }

    func stop() {
        hostCheckTimer?.invalidate()
        hostCheckTimer = nil
    }

    func showPopover(relativeTo anchorView: NSView? = nil) {
        onRefreshBeforeShow()
        guard let button = anchorView ?? statusItem?.button else { return }
        // 锚点按钮尚未真正挂载到菜单栏（window 为 nil）时，
        // NSPopover 会把弹窗回退到屏幕左下角。此时改为排队等待。
        guard button.window != nil else {
            presentPopoverWhenReady()
            return
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// 等 status item 真正挂载到菜单栏后再弹出，避免锚点无效时 NSPopover 回退到屏幕左下角。
    func presentPopoverWhenReady() {
        var attempts = 0
        func tryPresent() {
            attempts += 1
            guard let button = statusItem?.button,
                  let window = button.window,
                  window.screen != nil,
                  window.frame.width > 0,
                  window.frame.height > 0 else {
                if attempts < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        tryPresent()
                    }
                }
                return
            }
            showPopover(relativeTo: button)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            tryPresent()
        }
    }

    /// 从弹窗跳到别的窗口时直接收起弹窗（像菜单项一样），不让淡出动画和新窗口的入场动画抢帧。
    func closePopoverImmediately() {
        guard popover.isShown else { return }
        popover.animates = false
        popover.performClose(nil)
        popover.animates = true
    }

    func update(text: String, color: NSColor, displayMode: StatusBarDisplayMode) {
        let colorKey = statusBarColorKey(color)
        guard text != lastStatusBarText || colorKey != lastStatusBarColorKey else { return }
        lastStatusBarText = text
        lastStatusBarColorKey = colorKey
        statusItem?.button?.attributedTitle = statusBarAttributedTitle(text)
        switch displayMode {
        case .estimatedDBA:
            statusItem?.button?.toolTip = text == "--" ? "当前无可信 dBA 估算" : "实时估算 ≈\(text) dBA"
        case .sevenDayDose:
            statusItem?.button?.toolTip = "过去 7 天估算声暴露 \(text)"
        case .rmsDBFS:
            statusItem?.button?.toolTip = text == "--" ? "当前无音频" : "RMS(A) \(text) dBFS"
        }
    }

    // MARK: - NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) {
        onPopoverWillShow()
    }

    /// 关闭动画一开始就停掉弹窗里的逐帧动画和 10 Hz 刷新：窗口淡出时系统不再取走画面，
    /// 这时再重绘会让主线程每帧干等约 100 ms，关弹窗、从弹窗打开主窗口都会卡半秒多。
    func popoverWillClose(_ notification: Notification) {
        onPopoverWillClose()
    }

    // MARK: - Private

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        showPopover(relativeTo: sender as? NSView)
    }

    private func installStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else {
            // button 偶尔在 app 启动早期尚未就绪，稍后重试，避免菜单栏图标静默缺失。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.statusItem?.button == nil else { return }
                self.installStatusItem()
            }
            return
        }
        // 菜单栏标记：创建时必须立刻有非空内容——macOS 26 的菜单栏宿主按
        // “创建时的内容”截图渲染；若创建时为空，上栏后是空白槽位，后续改 title 也不会更新。
        button.image = nil
        button.imagePosition = .noImage
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        button.attributedTitle = statusBarAttributedTitle("🎧 --")
        button.action = #selector(togglePopover(_:))
        button.target = self
        button.toolTip = "听力暴露监测"
        button.needsDisplay = true
        AppDiagnostics.log(
            "install done: frame=\(String(describing: button.window?.frame)) mainScreen=\(String(describing: NSScreen.main?.frame))"
        )
    }

    private func checkMenuBarHost() {
        guard let button = statusItem?.button else { return }
        let height = button.window?.frame.height ?? 0
        MenuBarHostStatus.unhosted = height < 25
        AppDiagnostics.log("menu bar host check: height=\(height) unhosted=\(MenuBarHostStatus.unhosted)")
    }

    /// 菜单栏状态项统一使用白色文字；深色菜单栏/壁纸下更清晰。
    private func statusBarAttributedTitle(_ text: String) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: statusItem?.button?.font
                    ?? NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
    }

    private func statusBarColorKey(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        return String(
            format: "%.2f-%.2f-%.2f-%.2f",
            rgb.redComponent,
            rgb.greenComponent,
            rgb.blueComponent,
            rgb.alphaComponent
        )
    }
}
