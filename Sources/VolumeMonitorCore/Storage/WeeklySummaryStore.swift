import Foundation

private struct WeeklySummaryFile: Codable {
    var schemaVersion = 1
    var weeks: [WeeklySummary] = []
}

/// 已结束的周汇总存档（永久保留），本周按分钟明细实时计算。
@MainActor
public final class WeeklySummaryStore {
    public static let shared = WeeklySummaryStore()
    public static let fileName = "weekly-summaries-v1.json"

    public private(set) var archivedWeeks: [WeeklySummary] = []
    private let fileURL: URL?
    private let dataStore: LocalDataStore

    public init(
        directoryURL: URL? = AppStoragePaths.defaultApplicationSupportDirectory(),
        dataStore: LocalDataStore = .shared
    ) {
        fileURL = directoryURL?.appendingPathComponent(Self.fileName)
        self.dataStore = dataStore
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            archivedWeeks = (try? decoder.decode(WeeklySummaryFile.self, from: data).weeks) ?? []
        }
    }

    /// 分钟明细保留期，与 ExposureService 的裁剪一致。
    public static let detailRetention: TimeInterval = 8 * 7 * 24 * 60 * 60

    /// 把已结束的周写入存档。明细仍完整保留的周按最新数据更新；
    /// 已被裁剪过的周只在没有存档时写入，绝不用残缺数据覆盖旧存档。
    @discardableResult
    public func archiveCompletedWeeks(now: Date = .now) -> Bool {
        let calendar = WeeklySummaryBuilder.calendar
        let currentWeek = WeeklySummaryBuilder.weekStart(for: now, calendar: calendar)
        let pruneCutoff = now.addingTimeInterval(-Self.detailRetention)
        var byWeek = Dictionary(uniqueKeysWithValues: archivedWeeks.map { ($0.weekStart, $0) })
        var changed = false
        for week in WeeklySummaryBuilder.build(from: dataStore.exposureBuckets, calendar: calendar)
        where week.weekStart < currentWeek {
            let detailIntact = week.weekStart >= pruneCutoff
            guard detailIntact || byWeek[week.weekStart] == nil,
                  byWeek[week.weekStart] != week else { continue }
            byWeek[week.weekStart] = week
            changed = true
        }
        guard changed else { return false }
        archivedWeeks = byWeek.values.sorted { $0.weekStart < $1.weekStart }
        persist()
        return true
    }

    /// 本周（进行中）的实时汇总。
    public func currentWeek(now: Date = .now) -> WeeklySummary {
        let calendar = WeeklySummaryBuilder.calendar
        let start = WeeklySummaryBuilder.weekStart(for: now, calendar: calendar)
        let buckets = dataStore.exposureBuckets.filter { $0.minute >= start }
        return WeeklySummaryBuilder.build(from: buckets, calendar: calendar).first
            ?? WeeklySummary(weekStart: start)
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(WeeklySummaryFile(weeks: archivedWeeks))
                .write(to: fileURL, options: [.atomic])
        } catch {
            NSLog("VolumeMonitor weekly summary persistence failed: %@", error.localizedDescription)
        }
    }
}
