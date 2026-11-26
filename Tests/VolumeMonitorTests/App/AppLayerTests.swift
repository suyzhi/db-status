import CoreGraphics
import Foundation
import SwiftUI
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

    @Test func capsulePetalProducesRoundedCapsuleBoundsAndSupportsInsetAndAnimation() {
        let rect = CGRect(x: 0, y: 0, width: 280, height: 280)
        var petal = CapsulePetal(innerRadius: 30, length: 64, thickness: 16)
        let bounds = petal.path(in: rect).boundingRect

        #expect(abs(bounds.minX - 170) < 0.01)
        #expect(abs(bounds.maxX - 234) < 0.01)
        #expect(abs(bounds.minY - 132) < 0.01)
        #expect(abs(bounds.maxY - 148) < 0.01)

        // 圆胶囊两端应为圆弧，外接矩形四个直角顶点不在路径内，中轴左右端点在路径内。
        let path = petal.path(in: rect)
        #expect(!path.contains(CGPoint(x: bounds.minX + 0.5, y: bounds.minY + 0.5)))
        #expect(!path.contains(CGPoint(x: bounds.maxX - 0.5, y: bounds.maxY - 0.5)))
        #expect(path.contains(CGPoint(x: bounds.minX + 2, y: bounds.midY)))
        #expect(path.contains(CGPoint(x: bounds.maxX - 2, y: bounds.midY)))

        // InsettableShape 内缩后宽高按 2*inset 缩小，且 animatableData 驱动长度变化。
        let insetBounds = petal.inset(by: 1).path(in: rect).boundingRect
        #expect(abs(insetBounds.width - 62) < 0.01)
        #expect(abs(insetBounds.height - 14) < 0.01)

        petal.animatableData = 24
        let shrunkBounds = petal.path(in: rect).boundingRect
        #expect(abs(shrunkBounds.width - 24) < 0.01)
    }
}
