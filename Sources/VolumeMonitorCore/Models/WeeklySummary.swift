import Foundation

/// 一个自然周（周一 00:00 起）的声暴露汇总。
///
/// 分钟级明细只保留 8 周，周汇总单独存档并永久保留。保存的是原始能量与时长，
/// 暴露百分比按查看时选择的 WHO 模式换算。
public struct WeeklySummary: Codable, Sendable, Equatable, Identifiable {
    public var id: Date { weekStart }
    public let weekStart: Date
    public var energy: Double
    public var listeningSeconds: Double
    public var maxLAF: Double?
    /// 周一到周日，每天的能量与收听时长。
    public var dailyEnergy: [Double]
    public var dailySeconds: [Double]
    public var appEnergy: [String: Double]
    public var deviceEnergy: [String: Double]

    public init(weekStart: Date) {
        self.weekStart = weekStart
        energy = 0
        listeningSeconds = 0
        maxLAF = nil
        dailyEnergy = Array(repeating: 0, count: 7)
        dailySeconds = Array(repeating: 0, count: 7)
        appEnergy = [:]
        deviceEnergy = [:]
    }

    public func dosePercent(mode: ExposureMode) -> Double {
        ExposureMath.doseFraction(normalizedEnergyAt80: energy, mode: mode) * 100
    }

    public var equivalentLevelDBA: Double? {
        ExposureMath.equivalentLevelDBA(normalizedEnergyAt80: energy, duration: listeningSeconds)
    }

    /// 能量最高的一天（0 = 周一）。
    public var loudestDay: (index: Int, levelDBA: Double?, seconds: Double)? {
        guard let index = dailyEnergy.indices.max(by: { dailyEnergy[$0] < dailyEnergy[$1] }),
              dailyEnergy[index] > 0 else { return nil }
        return (
            index,
            ExposureMath.equivalentLevelDBA(
                normalizedEnergyAt80: dailyEnergy[index],
                duration: dailySeconds[index]
            ),
            dailySeconds[index]
        )
    }

    /// 未能归到具体 App 的能量（旧数据或识别失败）。
    public var unattributedEnergy: Double {
        max(0, energy - appEnergy.values.reduce(0, +))
    }
}

public enum WeeklySummaryBuilder {
    /// 周一为一周的第一天，与本地时区一致。
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    public static func weekStart(for date: Date, calendar: Calendar = calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    public static func build(
        from buckets: [ExposureBucket],
        calendar: Calendar = calendar
    ) -> [WeeklySummary] {
        var weeks: [Date: WeeklySummary] = [:]
        // 日历计算很慢（每次数微秒），5 万条分钟记录逐条算会卡界面：按本地日期缓存。
        var dayCache: [Int: (start: Date, day: Int)] = [:]
        let timeZone = calendar.timeZone
        for bucket in buckets where bucket.measuredDuration > 0 {
            let local = bucket.minute.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: bucket.minute))
            let dayKey = Int((local / 86_400).rounded(.down))
            let cached: (start: Date, day: Int)
            if let hit = dayCache[dayKey] {
                cached = hit
            } else {
                let start = weekStart(for: bucket.minute, calendar: calendar)
                let day = min(6, max(0, calendar.dateComponents(
                    [.day],
                    from: start,
                    to: calendar.startOfDay(for: bucket.minute)
                ).day ?? 0))
                cached = (start, day)
                dayCache[dayKey] = cached
            }
            let start = cached.start
            let day = cached.day
            var summary = weeks[start] ?? WeeklySummary(weekStart: start)
            summary.energy += bucket.normalizedEnergyAt80Seconds
            summary.listeningSeconds += bucket.measuredDuration
            summary.dailyEnergy[day] += bucket.normalizedEnergyAt80Seconds
            summary.dailySeconds[day] += bucket.measuredDuration
            summary.maxLAF = max(summary.maxLAF ?? bucket.peakDBA, bucket.peakDBA)
            summary.deviceEnergy[bucket.deviceUID, default: 0] += bucket.normalizedEnergyAt80Seconds
            for (app, energy) in bucket.appEnergy ?? [:] {
                summary.appEnergy[app, default: 0] += energy
            }
            weeks[start] = summary
        }
        return weeks.values.sorted { $0.weekStart < $1.weekStart }
    }
}
