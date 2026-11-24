import Foundation

/// 统一管理本机 Application Support 下的持久化目录与默认文件路径。
public enum AppStoragePaths {
    public static func defaultApplicationSupportDirectory() -> URL? {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first?.appendingPathComponent("VolumeMonitor", isDirectory: true)
    }
}
