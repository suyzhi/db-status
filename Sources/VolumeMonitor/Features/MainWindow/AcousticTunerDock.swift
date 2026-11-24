import AppKit
import SwiftUI

/// 底部悬浮「磁吸声学调频切页仪」：
/// 支持点击、横向拖拽调频（带触控板物理阻尼顿感）、以及悬停滚轮拨频三种交互。
struct AcousticTunerDock: View {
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
