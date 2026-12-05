import Foundation

public enum FirstLaunch {

    private static let key = "analytics.firstLaunchAt"
    private static let openKey = "analytics.firstOpenSent"

    @discardableResult
    public static func recordLaunch(
        sendingTo analytics: any AnalyticsClient,
        hasPriorData: Bool = false,
        sentBefore: Bool = false,
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> FirstOpenKind? {
        let wasStamped = defaults.object(forKey: key) != nil
        if !wasStamped {
            defaults.set(now.timeIntervalSince1970, forKey: key)
        }
        guard !defaults.bool(forKey: openKey) else { return nil }
        defaults.set(true, forKey: openKey)
        guard !sentBefore else { return nil }
        let kind: FirstOpenKind = (wasStamped || hasPriorData) ? .upgraded : .fresh
        analytics.track(CommonEvent.firstOpen(kind: kind))
        return kind
    }

    @discardableResult
    public static func recordLaunch(
        sendingTo analytics: any AnalyticsClient,
        hasPriorData: Bool = false,
        sentBefore: Bool = false,
        defaults: UserDefaults = .standard,
        now: Date = Date(),
        kind: (FirstOpenKind) -> String
    ) -> String? {
        let wasStamped = defaults.object(forKey: key) != nil
        if !wasStamped {
            defaults.set(now.timeIntervalSince1970, forKey: key)
        }
        guard !defaults.bool(forKey: openKey) else { return nil }
        defaults.set(true, forKey: openKey)
        guard !sentBefore else { return nil }
        let suggested: FirstOpenKind = (wasStamped || hasPriorData) ? .upgraded : .fresh
        let value = kind(suggested)
        analytics.track(FirstOpenEvent(value: value))
        return value
    }

    public static func daysSince(defaults: UserDefaults = .standard, now: Date = Date()) -> Int {
        let stored = defaults.double(forKey: key)
        guard stored > 0 else { return 0 }
        let elapsed = now.timeIntervalSince1970 - stored
        return max(0, Int(elapsed / 86_400))
    }

    public static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: openKey)
    }
}

struct FirstOpenEvent: AnalyticsEvent, Equatable {
    let value: String

    var name: String { CommonEvent.firstOpen(kind: .fresh).name }
    var parameters: [String: AnalyticsValue] { ["kind": .text(value)] }
    var kind: EventKind { .outcome }
    var dedup: DedupScope { .install }
}
