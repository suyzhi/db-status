import AppKit
import Combine
import SwiftUI

/// 视图内部的动画状态。本机只有 Command Line Tools，没有 SwiftUI 宏插件，
/// `@State` 无法编译，用 `@StateObject` + 这个容器代替。
final class ViewState<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

/// 全应用统一的纯中性 macOS 视觉令牌。浅色 / 深色各一套，严格跟随系统外观；
/// 90% 画面为无色偏黑白灰，仅在声级分区与关键状态处使用克制语义色。
enum Theme {
    // 语义声级色（Apple 级克制饱和度，浅/深色分别校对比度）
    static let safe = dynamic(light: 0x248A3D, dark: 0x30D158)
    static let caution = dynamic(light: 0xB25000, dark: 0xFF9F0A)
    static let loud = dynamic(light: 0xD70015, dark: 0xFF453A)

    // 主交互强调色（供校准向导与必要系统强调使用）
    static let accent = dynamic(light: 0x0071E3, dark: 0x0A84FF)

    // 纯正无色偏中性灰阶（针对 macOS 毛玻璃弹窗提高对比度，保证文字与刻度清晰锐利）
    static let windowBackground = dynamic(light: 0xF5F5F7, dark: 0x161618)
    static let popoverBackdrop = dynamicAlpha(light: 0xFAFAFC, lightAlpha: 0.78, dark: 0x1A1A1D, darkAlpha: 0.78)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1E1E21)
    static let cardStroke = dynamicAlpha(light: 0x000000, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let hairline = dynamicAlpha(light: 0x000000, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.16)
    static let footerTint = dynamicAlpha(light: 0x000000, lightAlpha: 0.04, dark: 0xFFFFFF, darkAlpha: 0.045)
    static let hoverFill = dynamicAlpha(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let badgeFill = dynamicAlpha(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.12)

    static let ink = Color(nsColor: .labelColor)
    static let inkSecondary = dynamic(light: 0x424247, dark: 0xBEBEC4)
    static let inkTertiary = dynamic(light: 0x5C5C62, dark: 0x98989F)
    static let track = dynamicAlpha(light: 0x000000, lightAlpha: 0.16, dark: 0xFFFFFF, darkAlpha: 0.20)
    static let tickUnlit = dynamicAlpha(light: 0x000000, lightAlpha: 0.25, dark: 0xFFFFFF, darkAlpha: 0.28)

    // 兼容现有引用（花瓣与标记全面转为克制中性灰阶）
    static let petal = dynamicAlpha(light: 0x000000, lightAlpha: 0.13, dark: 0xFFFFFF, darkAlpha: 0.16)
    static let petalToday = ink
    static let marker = inkSecondary

    static let safeChip = Color(hex: 0x248A3D)
    static let cautionChip = Color(hex: 0xB25000)
    static let loudChip = Color(hex: 0xD70015)

    static func doseColor(for fraction: Double) -> Color {
        if fraction >= 1.0 { return loud }
        if fraction >= 0.8 { return caution }
        return ink
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        dynamicAlpha(light: light, lightAlpha: 1, dark: dark, darkAlpha: 1)
    }

    private static func dynamicAlpha(light: UInt32, lightAlpha: CGFloat, dark: UInt32, darkAlpha: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

/// 声级分区：≤80 安全、80~85 注意、>85 偏响（WHO 成人周参考 80 dBA；85 dBA 为职业噪声常用警戒线）。
enum LevelZone: Equatable {
    case safe, caution, loud

    static let meterRange: ClosedRange<Double> = 40...100
    static let cautionThreshold = 80.0
    static let loudThreshold = 85.0

    init(dBA: Double) {
        if dBA > Self.loudThreshold {
            self = .loud
        } else if dBA > Self.cautionThreshold {
            self = .caution
        } else {
            self = .safe
        }
    }

    var label: String {
        switch self {
        case .safe: "安全"
        case .caution: "注意"
        case .loud: "偏响"
        }
    }

    var color: Color {
        switch self {
        case .safe: Theme.safe
        case .caution: Theme.caution
        case .loud: Theme.loud
        }
    }

    var chipColor: Color {
        switch self {
        case .safe: Theme.safeChip
        case .caution: Theme.cautionChip
        case .loud: Theme.loudChip
        }
    }

    var nsColor: NSColor {
        switch self {
        case .safe: .systemGreen
        case .caution: .systemOrange
        case .loud: .systemRed
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(hex: hex))
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
