import Foundation

/// v1 单文件格式：档案与声暴露桶放在同一个 JSON 里整体重写。
private struct LegacyPersistedState: Codable {
    var schemaVersion = 1
    var profiles: [TransducerProfile] = []
    var exposureBuckets: [ExposureBucket] = []
}

private struct AnnotationsFile: Codable {
    var schemaVersion = 1
    var annotations: [ExposureAnnotation] = []
}

/// v2 档案文件：内容小、变更少，整体原子重写即可。
private struct ProfilesFile: Codable {
    var schemaVersion = 2
    var profiles: [TransducerProfile] = []
}

@MainActor
public final class LocalDataStore {
    public static let shared = LocalDataStore()

    public static let profilesFileName = "profiles-v2.json"
    public static let bucketsFileName = "exposure-buckets-v2.ndjson"
    public static let legacyFileName = "monitoring-data-v1.json"
    public static let annotationsFileName = "annotations-v1.json"

    public private(set) var profiles: [TransducerProfile]
    public private(set) var exposureBuckets: [ExposureBucket]
    public private(set) var annotations: [ExposureAnnotation] = []
    /// minute → exposureBuckets 下标。避免每分钟都做一次 O(n) 线性查找。
    private var bucketIndexByMinute: [Date: Int] = [:]
    /// 载入或迁移过程中的降级说明，供诊断使用。
    public private(set) var lastLoadWarning: String?

    private let profilesURL: URL?
    private let bucketsURL: URL?
    private let legacyURL: URL?
    private let annotationsURL: URL?

    public init(directoryURL: URL? = AppStoragePaths.defaultApplicationSupportDirectory()) {
        let profilesURL = directoryURL?.appendingPathComponent(Self.profilesFileName)
        let bucketsURL = directoryURL?.appendingPathComponent(Self.bucketsFileName)
        let legacyURL = directoryURL?.appendingPathComponent(Self.legacyFileName)
        self.profilesURL = profilesURL
        self.bucketsURL = bucketsURL
        self.legacyURL = legacyURL
        annotationsURL = directoryURL?.appendingPathComponent(Self.annotationsFileName)

        let fileManager = FileManager.default
        let profilesExist = profilesURL.map { fileManager.fileExists(atPath: $0.path) } ?? false
        let bucketsExist = bucketsURL.map { fileManager.fileExists(atPath: $0.path) } ?? false

        var warning: String?
        // 只有 v2 文件缺失时才去解析体积较大的 v1 文件。
        var legacyState: LegacyPersistedState?
        if (!profilesExist || !bucketsExist), let legacyURL,
           fileManager.fileExists(atPath: legacyURL.path) {
            if let data = try? Data(contentsOf: legacyURL),
               let state = try? JSONDecoder().decode(LegacyPersistedState.self, from: data) {
                legacyState = state
            } else {
                warning = "旧的监测数据文件无法读取，已从空数据开始（原文件未改动）"
            }
        }

        if profilesExist, let profilesURL,
           let data = try? Data(contentsOf: profilesURL),
           let state = try? JSONDecoder().decode(ProfilesFile.self, from: data) {
            profiles = state.profiles
        } else {
            profiles = legacyState?.profiles ?? []
        }

        if bucketsExist, let bucketsURL {
            let result = LocalDataStore.readBucketFile(at: bucketsURL)
            exposureBuckets = result.buckets
            warning = result.warning ?? warning
        } else if let legacyState {
            exposureBuckets = LocalDataStore.coalesced(legacyState.exposureBuckets)
        } else {
            exposureBuckets = []
        }

        lastLoadWarning = warning
        rebuildBucketIndex()
        if let annotationsURL,
           let data = try? Data(contentsOf: annotationsURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            annotations = (try? decoder.decode(AnnotationsFile.self, from: data).annotations) ?? []
        }

        if !profilesExist || !bucketsExist {
            migrateLegacyFilesIfNeeded(
                hasLegacyState: legacyState != nil,
                profilesExist: profilesExist,
                bucketsExist: bucketsExist
            )
        }
        if let warning {
            NSLog("VolumeMonitor monitoring data: %@", warning)
        }
    }

    public func upsert(profile: TransducerProfile) throws {
        profiles.removeAll { $0.id == profile.id || $0.deviceUID == profile.deviceUID }
        profiles.append(profile)
        try writeProfilesFile()
    }

    public func addAnnotation(_ annotation: ExposureAnnotation) throws {
        annotations.append(annotation)
        annotations.sort { $0.date < $1.date }
        guard let annotationsURL else { return }
        try FileManager.default.createDirectory(
            at: annotationsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(AnnotationsFile(annotations: annotations))
            .write(to: annotationsURL, options: [.atomic])
    }

    public func removeProfile(deviceUID: String) throws {
        profiles.removeAll { $0.deviceUID == deviceUID }
        try writeProfilesFile()
    }

    /// 合并一个分钟桶：内存按下标 O(1) 合并，磁盘只追加一行。
    public func merge(bucket: ExposureBucket) throws {
        if let index = bucketIndexByMinute[bucket.minute], index < exposureBuckets.count {
            exposureBuckets[index].absorb(bucket)
        } else {
            bucketIndexByMinute[bucket.minute] = exposureBuckets.count
            exposureBuckets.append(bucket)
        }
        try appendBucketLine(bucket)
    }

    public func pruneBuckets(before cutoff: Date) throws {
        guard exposureBuckets.contains(where: { $0.minute < cutoff }) else { return }
        exposureBuckets.removeAll { $0.minute < cutoff }
        rebuildBucketIndex()
        try compactBucketsFile()
    }

    private func rebuildBucketIndex() {
        bucketIndexByMinute.removeAll(keepingCapacity: true)
        bucketIndexByMinute.reserveCapacity(exposureBuckets.count)
        for (index, bucket) in exposureBuckets.enumerated() {
            bucketIndexByMinute[bucket.minute] = index
        }
    }

    // MARK: - 磁盘读写

    private func migrateLegacyFilesIfNeeded(
        hasLegacyState: Bool,
        profilesExist: Bool,
        bucketsExist: Bool
    ) {
        guard hasLegacyState else { return }
        var migrated = false
        if !profilesExist {
            do {
                try writeProfilesFile()
                migrated = true
            } catch {
                NSLog("VolumeMonitor profile migration failed: %@", error.localizedDescription)
            }
        }
        if !bucketsExist {
            do {
                try compactBucketsFile()
                migrated = true
            } catch {
                NSLog("VolumeMonitor bucket migration failed: %@", error.localizedDescription)
            }
        }
        if migrated {
            // v1 原文件保持不动，随时可以回退到旧版本。
            NSLog("VolumeMonitor migrated monitoring data to v2 format")
        }
    }

    private func writeProfilesFile() throws {
        guard let profilesURL else { return }
        try FileManager.default.createDirectory(
            at: profilesURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(ProfilesFile(profiles: profiles))
        try data.write(to: profilesURL, options: [.atomic, .completeFileProtection])
    }

    /// 追加一行 NDJSON；崩溃留下的半行会先补换行，避免两条记录粘连。
    private func appendBucketLine(_ bucket: ExposureBucket) throws {
        guard let bucketsURL else { return }
        try FileManager.default.createDirectory(
            at: bucketsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var payload = try encoder.encode(bucket)
        payload.append(0x0A)

        guard FileManager.default.fileExists(atPath: bucketsURL.path) else {
            try payload.write(to: bucketsURL, options: [.atomic, .completeFileProtection])
            return
        }

        let handle = try FileHandle(forUpdating: bucketsURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            let lastByte = try handle.read(upToCount: 1)
            try handle.seekToEnd()
            if lastByte?.first != 0x0A {
                try handle.write(contentsOf: Data([0x0A]))
            }
        }
        try handle.write(contentsOf: payload)
    }

    /// 全量重写（迁移与裁剪时使用）。
    private func compactBucketsFile() throws {
        guard let bucketsURL else { return }
        try FileManager.default.createDirectory(
            at: bucketsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = Data()
        for bucket in exposureBuckets.sorted(by: { $0.minute < $1.minute }) {
            data.append(try encoder.encode(bucket))
            data.append(0x0A)
        }
        try data.write(to: bucketsURL, options: [.atomic, .completeFileProtection])
    }

    private struct BucketReadResult {
        var buckets: [ExposureBucket]
        var warning: String?
    }

    private static func readBucketFile(at url: URL) -> BucketReadResult {
        guard let data = try? Data(contentsOf: url) else {
            return BucketReadResult(buckets: [], warning: "声暴露数据无法读取，已从空数据开始")
        }
        let decoder = JSONDecoder()
        var buckets: [ExposureBucket] = []
        var indexByMinute: [Date: Int] = [:]
        var skipped = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let bucket = try? decoder.decode(ExposureBucket.self, from: line) else {
                skipped += 1
                continue
            }
            if let index = indexByMinute[bucket.minute] {
                buckets[index].absorb(bucket)
            } else {
                indexByMinute[bucket.minute] = buckets.count
                buckets.append(bucket)
            }
        }
        buckets.sort { $0.minute < $1.minute }
        return BucketReadResult(
            buckets: buckets,
            warning: skipped > 0 ? "\(skipped) 条声暴露记录无法解析，已跳过" : nil
        )
    }

    /// 同一分钟的重复记录按「能量/时长相加、峰值取大」合并。
    public static func coalesced(_ buckets: [ExposureBucket]) -> [ExposureBucket] {
        var result: [ExposureBucket] = []
        var indexByMinute: [Date: Int] = [:]
        for bucket in buckets {
            if let index = indexByMinute[bucket.minute] {
                result[index].absorb(bucket)
            } else {
                indexByMinute[bucket.minute] = result.count
                result.append(bucket)
            }
        }
        result.sort { $0.minute < $1.minute }
        return result
    }
}
