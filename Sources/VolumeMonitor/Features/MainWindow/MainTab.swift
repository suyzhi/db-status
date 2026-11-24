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
