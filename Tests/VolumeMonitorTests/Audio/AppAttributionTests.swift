import Foundation
import Testing
import VolumeMonitorAudio
import VolumeMonitorCore

@Suite struct AppAttributionTests {
    @Test func helperProcessesFoldIntoTheirApps() {
        #expect(AppAudioAttributionMonitor.appKey(bundleID: "com.google.Chrome.helper", pid: 1) == "com.google.Chrome")
        #expect(AppAudioAttributionMonitor.appKey(bundleID: "com.google.Chrome.helper.renderer", pid: 1) == "com.google.Chrome")
        #expect(AppAudioAttributionMonitor.appKey(bundleID: "com.microsoft.edgemac.helper", pid: 1) == "com.microsoft.edgemac")
        #expect(AppAudioAttributionMonitor.appKey(bundleID: "com.apple.WebKit.GPU", pid: 1) == AppAudioAttributionMonitor.webKitKey)
        #expect(AppAudioAttributionMonitor.appKey(bundleID: "org.mozilla.plugincontainer", pid: 1) == "org.mozilla.firefox")
        #expect(AppAudioAttributionMonitor.appKey(bundleID: "com.netease.163music", pid: 1) == "com.netease.163music")
    }

    @Test @MainActor func exposureIsSplitByAppShareAndSumsToTotal() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VolumeMonitorTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LocalDataStore(directoryURL: directory)
        let defaults = try #require(UserDefaults(suiteName: "VolumeMonitorTests-\(UUID().uuidString)"))
        let service = ExposureService(store: data, preferences: AppPreferences(defaults: defaults))
        let minute = Date(timeIntervalSince1970: 1_790_000_040)
        _ = service.ingest(levelDBA: 80, peakDBA: 85, duration: 10, deviceUID: "jack",
                           currentLevelDBA: 80, appEnergy: ["music": 3, "chrome": 1], at: minute)
        _ = service.ingest(levelDBA: 80, peakDBA: 85, duration: 10, deviceUID: "jack",
                           currentLevelDBA: 80, appEnergy: [:], at: minute.addingTimeInterval(1))
        service.flush()
        let bucket = try #require(data.exposureBuckets.first)
        #expect(abs(bucket.normalizedEnergyAt80Seconds - 20) < 1e-9)
        #expect(abs((bucket.appEnergy?["music"] ?? 0) - 7.5) < 1e-9)
        #expect(abs((bucket.appEnergy?["chrome"] ?? 0) - 2.5) < 1e-9)

        let reloaded = LocalDataStore(directoryURL: directory)
        #expect(reloaded.exposureBuckets.first?.appEnergy == bucket.appEnergy)
    }
}
