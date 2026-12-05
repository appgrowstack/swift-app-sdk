import Foundation
import os

public final class DedupingAnalytics: AnalyticsClient, Sendable {

    private let wrapped: any AnalyticsClient

    nonisolated(unsafe) private let defaults: UserDefaults

    private let firedThisSession = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    private let installFlags = OSAllocatedUnfairLock()

    public init(_ wrapped: any AnalyticsClient, defaults: UserDefaults = .standard) {
        self.wrapped = wrapped
        self.defaults = defaults
    }

    public func track(_ event: any AnalyticsEvent) {
        guard shouldSend(event) else { return }
        wrapped.track(event)
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {
        wrapped.setUserProperty(property)
    }

    private func shouldSend(_ event: any AnalyticsEvent) -> Bool {
        switch event.dedup {
        case .always:
            return true
        case .session:
            let key = event.dedupKey
            return firedThisSession.withLock { $0.insert(key).inserted }
        case .install:
            let key = Self.installKey(for: event.dedupKey)
            installFlags.lock()
            defer { installFlags.unlock() }
            guard !defaults.bool(forKey: key) else { return false }
            defaults.set(true, forKey: key)
            return true
        }
    }

    static func installKey(for dedupKey: String) -> String {
        "analytics.fired.\(dedupKey)"
    }
}
