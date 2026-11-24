import Combine
import Foundation
import VolumeMonitorCore

@MainActor
final class WeeklySummaryViewModel: ObservableObject {
    @Published private(set) var current: WeeklySummary
    @Published private(set) var archived: [WeeklySummary] = []
    @Published private(set) var mode: ExposureMode
    @Published private(set) var annotations: [ExposureAnnotation] = []

    private let store: WeeklySummaryStore
    private let dataStore: LocalDataStore
    private let preferences: AppPreferences
    private let profiles: ProfileRepository

    init(
        store: WeeklySummaryStore = .shared,
        dataStore: LocalDataStore = .shared,
        preferences: AppPreferences = .shared,
        profiles: ProfileRepository
    ) {
        self.store = store
        self.dataStore = dataStore
        self.preferences = preferences
        self.profiles = profiles
        current = store.currentWeek()
        mode = preferences.exposureMode
        reload()
    }

    /// 归档在启动时和每小时做一次；这里只读存档和本周实时数据，打开页面不卡。
    func reload() {
        let newCurrent = store.currentWeek()
        if newCurrent != current { current = newCurrent }
        let newArchived = Array(store.archivedWeeks.reversed())
        if newArchived != archived { archived = newArchived }
        if preferences.exposureMode != mode { mode = preferences.exposureMode }
        let newAnnotations = dataStore.annotations
        if newAnnotations != annotations { annotations = newAnnotations }
    }

    var chartWeeks: [WeeklySummary] {
        Array((archived.reversed() + [current]).suffix(26))
    }

    func annotations(in week: WeeklySummary) -> [ExposureAnnotation] {
        let end = week.weekStart.addingTimeInterval(7 * 24 * 60 * 60)
        return annotations.filter { $0.date >= week.weekStart && $0.date < end }
    }

    func deviceName(_ uid: String) -> String {
        profiles.profile(for: uid)?.name ?? uid
    }
}
