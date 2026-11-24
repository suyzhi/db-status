import Foundation

@MainActor
public final class AppPreferences {
    public static let shared = AppPreferences()
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var monitoringEnabled: Bool {
        get { defaults.bool(forKey: "monitoringEnabled") }
        set { defaults.set(newValue, forKey: "monitoringEnabled") }
    }

    public var exposureMode: ExposureMode {
        get {
            ExposureMode(rawValue: defaults.string(forKey: "exposureMode") ?? "") ?? .adult
        }
        set { defaults.set(newValue.rawValue, forKey: "exposureMode") }
    }

    public var statusBarDisplayMode: StatusBarDisplayMode {
        get {
            StatusBarDisplayMode(rawValue: defaults.string(forKey: "statusBarDisplayMode") ?? "")
                ?? .estimatedDBA
        }
        set { defaults.set(newValue.rawValue, forKey: "statusBarDisplayMode") }
    }

    public var lastExposureNotificationThreshold: Double {
        get { defaults.double(forKey: "lastExposureNotificationThreshold") }
        set { defaults.set(newValue, forKey: "lastExposureNotificationThreshold") }
    }

    public var lastExposureNotificationDate: Date? {
        get { defaults.object(forKey: "lastExposureNotificationDate") as? Date }
        set { defaults.set(newValue, forKey: "lastExposureNotificationDate") }
    }
}
