import Foundation

public enum AnalyticsInternalDevice {

    static let key = "analytics.internalDevice"

    public static func isInternal(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    @discardableResult
    public static func mark(
        sendingTo analytics: any AnalyticsClient,
        defaults: UserDefaults = .standard,
        sendAgain: Bool = false
    ) -> Bool {
        guard sendAgain || !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        analytics.track(CommonEvent.internalDevice)
        return true
    }

    public static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

@available(*, deprecated, renamed: "AnalyticsInternalDevice")
public typealias InternalDevice = AnalyticsInternalDevice
