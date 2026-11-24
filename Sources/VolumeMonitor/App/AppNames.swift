import AppKit
import Foundation
import VolumeMonitorAudio

/// App 标识 → 显示名称（依赖 AppKit NSWorkspace，属于应用展示层）。
@MainActor
enum AppNames {
    nonisolated static let webKitKey = AppAudioAttributionMonitor.webKitKey
    private static var cache: [String: String] = [:]

    static func displayName(for key: String) -> String {
        if let cached = cache[key] { return cached }
        let name: String
        if key == webKitKey {
            name = "Safari / 网页内容"
        } else if key.hasPrefix("process:") {
            name = String(key.dropFirst("process:".count))
        } else if let running = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == key }),
            let localized = running.localizedName {
            name = localized
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) {
            name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
        } else {
            name = key
        }
        cache[key] = name
        return name
    }
}
