import Foundation

private struct CalibrationStoreState: Codable {
    var schemaVersion: Int
    var profiles: [CalibrationProfile]
}

public enum CalibrationStoreError: LocalizedError {
    case invalidProfile(String)

    public var errorDescription: String? {
        switch self {
        case .invalidProfile(let reason): "校准配置无效：\(reason)"
        }
    }
}

public enum CalibrationResolution: Equatable, Sendable {
    case active(CalibrationProfile)
    case outputMismatch(expectedDeviceName: String)
    case invalid(String)
    case notCalibrated
}

@MainActor
public final class CalibrationStore {
    public static let shared = CalibrationStore()
    public static let schemaVersion = 1

    public private(set) var profiles: [CalibrationProfile] = []
    public private(set) var lastLoadWarning: String?
    public let fileURL: URL?

    public init(fileURL: URL? = CalibrationStore.defaultFileURL()) {
        self.fileURL = fileURL
        load()
    }

    public func resolution(
        headphoneProfileID: UUID?,
        outputDeviceUID: String?
    ) -> CalibrationResolution {
        guard let headphoneProfileID else { return .notCalibrated }
        let candidates = profiles
            .filter { $0.headphoneProfileID == headphoneProfileID }
            .sorted { $0.createdAt > $1.createdAt }
        guard !candidates.isEmpty else { return .notCalibrated }
        guard let outputDeviceUID else {
            return .outputMismatch(expectedDeviceName: candidates[0].outputDeviceName)
        }
        guard let matching = candidates.first(where: { $0.outputDeviceUID == outputDeviceUID }) else {
            return .outputMismatch(expectedDeviceName: candidates[0].outputDeviceName)
        }
        if let issue = matching.commonValidationIssue
            ?? matching.frequencyValidationIssue
            ?? matching.volumeValidationIssue {
            return .invalid(issue)
        }
        return matching.isUsable ? .active(matching) : .invalid("配置没有可用的相对校准数据")
    }

    public func profile(headphoneProfileID: UUID, outputDeviceUID: String) -> CalibrationProfile? {
        guard case .active(let profile) = resolution(
            headphoneProfileID: headphoneProfileID,
            outputDeviceUID: outputDeviceUID
        ) else { return nil }
        return profile
    }

    public func save(_ profile: CalibrationProfile) throws {
        if let issue = profile.absoluteValidationIssue {
            throw CalibrationStoreError.invalidProfile(issue)
        }
        guard profile.isUsable else {
            let reason = profile.validationIssues.first ?? "没有通过有效性检查"
            throw CalibrationStoreError.invalidProfile(reason)
        }
        profiles.removeAll {
            $0.id == profile.id || (
                $0.headphoneProfileID == profile.headphoneProfileID &&
                $0.outputDeviceUID == profile.outputDeviceUID
            )
        }
        profiles.append(profile)
        try persist()
    }

    public func remove(headphoneProfileID: UUID, outputDeviceUID: String) throws {
        profiles.removeAll {
            $0.headphoneProfileID == headphoneProfileID &&
            $0.outputDeviceUID == outputDeviceUID
        }
        try persist()
    }

    private func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let state = try decoder.decode(CalibrationStoreState.self, from: data)
            guard state.schemaVersion == Self.schemaVersion else {
                lastLoadWarning = "校准文件版本不兼容，已使用标准估算模式"
                return
            }
            profiles = state.profiles
        } catch {
            profiles = []
            lastLoadWarning = "校准文件无法读取，已使用标准估算模式：\(error.localizedDescription)"
        }
    }

    private func persist() throws {
        guard let fileURL else { return }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let state = CalibrationStoreState(
            schemaVersion: Self.schemaVersion,
            profiles: profiles.sorted { $0.createdAt < $1.createdAt }
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(state).write(to: fileURL, options: [.atomic])
    }

    public static func defaultFileURL() -> URL? {
        AppStoragePaths.defaultApplicationSupportDirectory()?
            .appendingPathComponent("calibration-profiles.json")
    }
}
