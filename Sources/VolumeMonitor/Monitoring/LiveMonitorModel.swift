import Combine
import Foundation
import SwiftUI
import VolumeMonitorCore

/// 弹窗与主窗口共用的实时状态。由 MonitorController 每次刷新时更新，只在值变化时发布。
@MainActor
final class LiveMonitorModel: ObservableObject {
    enum NoticeAction: Equatable {
        case quickSetup, retry, resume
    }

    struct Notice: Equatable {
        var text: String
        var action: NoticeAction?
    }

    /// 实时声级（Fast 计权，随刷新频率变化），用于电平条和迷你波形。
    @Published var level: Double?
    /// 最近 2.5 秒内的衰减峰值（用于精密标尺的峰值刻度）。
    @Published var peakLevel: Double?
    /// 显示用数字：每秒更新一次的 1 秒等效声级（LAeq,1s），像声级计一样读得清。
    @Published var displayLevel: Double?
    @Published var volumePercent: Int?
    @Published var stateText = "正在启动"
    @Published var isActive = false
    @Published var deviceName = "—"
    @Published var subtitle = ""
    @Published var notice: Notice?
    @Published var warning: String?
    @Published var doseFraction = 0.0
    @Published var mode: ExposureMode = .adult
    @Published var todaySeconds = 0.0
    @Published var todayLevel: Double?
    @Published var days: [DailyExposureStat] = []
    @Published var samples: [LevelSample] = []
    @Published var monitoringEnabled = true
    /// 弹窗正在显示（关闭动画开始即为 false）；不显示时弹窗里的持续动画全部暂停。
    @Published var popoverShown = false
    /// 主窗口是否可见；用于控制概览页实时波形动画与刷新频率。
    @Published var mainWindowShown = false

    var zone: LevelZone? { displayLevel.map(LevelZone.init(dBA:)) }

    var statusDotColor: Color {
        guard isActive else { return Theme.inkTertiary }
        return zone?.color ?? Theme.safe
    }

    /// 供弹窗顶栏与概览页共用的右侧状态摘要（校准方式 · 系统音量%）。
    var statusMetadata: String {
        let shortSubtitle: String
        if let separator = subtitle.range(of: " · ") {
            shortSubtitle = String(subtitle[separator.upperBound...])
        } else {
            shortSubtitle = subtitle
        }
        var parts: [String] = []
        if !shortSubtitle.isEmpty { parts.append(shortSubtitle) }
        if let volume = volumePercent { parts.append("\(volume)%") }
        return parts.isEmpty ? stateText : parts.joined(separator: " · ")
    }

    var doseStatus: String {
        switch doseFraction {
        case ..<0.5: "额度充裕"
        case ..<0.8: "已用过半"
        case ..<1: "接近上限"
        default: "已超出参考额度"
        }
    }

    func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<LiveMonitorModel, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
}
