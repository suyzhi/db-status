import Foundation

@MainActor
public final class ProfileRepository {
    private let store: LocalDataStore

    public init(store: LocalDataStore = .shared) {
        self.store = store
    }

    public var allProfiles: [TransducerProfile] { store.profiles }

    public func profile(for deviceUID: String?) -> TransducerProfile? {
        guard let deviceUID else { return nil }
        return store.profiles.first { $0.deviceUID == deviceUID }
    }

    public func save(_ profile: TransducerProfile) throws {
        try store.upsert(profile: profile)
    }

    public func removeProfile(for deviceUID: String) throws {
        try store.removeProfile(deviceUID: deviceUID)
    }
}
