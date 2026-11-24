import Foundation
import Testing
import VolumeMonitorCore
@testable import VolumeMonitor

@MainActor
private final class RecordingAlertDeliverer: ExposureAlertDelivering {
    var authorizationRequests = 0
    var deliveredThresholds: [Double] = []

    func requestAuthorization() {
        authorizationRequests += 1
    }

    func deliverThresholdAlert(threshold: Double) {
        deliveredThresholds.append(threshold)
    }
}

@Suite @MainActor struct AppLayerTests {
    @Test func liveMonitorModelBuildsSharedStatusMetadata() {
        let model = LiveMonitorModel()
        model.stateText = "监测中"
        model.subtitle = "DT 1990 · 已校准"
        model.volumePercent = 50
        #expect(model.statusMetadata == "已校准 · 50%")

        model.subtitle = "未配置档案"
        model.volumePercent = nil
        #expect(model.statusMetadata == "未配置档案")

        model.subtitle = ""
        #expect(model.statusMetadata == "监测中")
    }

    @Test func exposureServiceDeliversThresholdAlertsViaInjectedDeliverer() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VolumeMonitorTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = try #require(UserDefaults(suiteName: "VolumeMonitorTests-\(UUID().uuidString)"))
        let deliverer = RecordingAlertDeliverer()
        let service = ExposureService(
            store: LocalDataStore(directoryURL: directory),
            preferences: AppPreferences(defaults: defaults),
            alertDeliverer: deliverer
        )
        service.requestNotificationAuthorization()
        #expect(deliverer.authorizationRequests == 1)

        // 116 dBA 下每 60 秒相当于 80 dBA 下的 60 * 10^3.6 ≈ 238,864 秒 (> 100% 额度)。
        let summary = service.ingest(
            levelDBA: 116,
            peakDBA: 116,
            duration: 60,
            deviceUID: "test-dev",
            currentLevelDBA: 116,
            at: .now
        )
        #expect(summary.doseFraction >= 1.0)
        #expect(deliverer.deliveredThresholds == [1.0])
    }
}
