import Combine
import Foundation
import VolumeMonitorCore

@MainActor
final class OverviewModel: ObservableObject {
    @Published private(set) var week: WeeklySummary
    @Published private(set) var annotations: [ExposureAnnotation] = []

    private let weeklyStore: WeeklySummaryStore
    private let dataStore: LocalDataStore

    init(
        weeklyStore: WeeklySummaryStore = .shared,
        dataStore: LocalDataStore = .shared
    ) {
        self.weeklyStore = weeklyStore
        self.dataStore = dataStore
        week = weeklyStore.currentWeek()
    }

    func reload() {
        let newWeek = weeklyStore.currentWeek()
        if newWeek != week { week = newWeek }
        let newAnnotations = Array(dataStore.annotations.suffix(3).reversed())
        if newAnnotations != annotations { annotations = newAnnotations }
    }

    /// 本周各 App 占比（从大到小，最多 4 个），以及未识别部分。
    var appShares: [(name: String, fraction: Double, unknown: Bool)] {
        guard week.energy > 0 else { return [] }
        var items = week.appEnergy
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { (name: AppNames.displayName(for: $0.key), fraction: $0.value / week.energy, unknown: false) }
        let unknown = week.unattributedEnergy / week.energy
        if unknown >= 0.01 { items.append((name: "未识别", fraction: unknown, unknown: true)) }
        return items
    }
}
