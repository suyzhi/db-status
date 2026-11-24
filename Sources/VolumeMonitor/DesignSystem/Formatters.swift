import Foundation

enum Formatters {
    static func hours(_ seconds: Double) -> String {
        seconds >= 3_600
            ? String(format: "%.1f 小时", seconds / 3_600)
            : String(format: "%.0f 分钟", seconds / 60)
    }

    static func shortHours(_ seconds: Double) -> String {
        String(format: "%.1fh", seconds / 3_600)
    }

    static func compactDuration(_ seconds: Double) -> String {
        seconds >= 3_600
            ? String(format: "%.1fh", seconds / 3_600)
            : String(format: "%.0f 分钟", seconds / 60)
    }

    static func percent(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f%%", value)
    }

    static let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

    static func weekday(_ date: Date) -> String {
        weekdaySymbols[Calendar.current.component(.weekday, from: date) - 1]
    }

    /// DateFormatter 只做格式化时线程安全；复用一个，避免每次渲染新建（新建很慢）。
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static func monthDay(_ date: Date) -> String {
        monthDayFormatter.string(from: date)
    }
}
