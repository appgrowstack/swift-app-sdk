import Foundation
import os

public final class AnalyticsSwitch: AnalyticsClient, Sendable {

    public static let defaultsKey = "analytics.sendingEnabled"

    private let wrapped: any AnalyticsClient
    private let onDisable: @Sendable () async -> Void
    private let enabled: OSAllocatedUnfairLock<Bool>

    nonisolated(unsafe) private let defaults: UserDefaults

    public init(
        _ wrapped: any AnalyticsClient,
        defaults: UserDefaults = .standard,
        enabledByDefault: Bool = true,
        onDisable: @escaping @Sendable () async -> Void = {}
    ) {
        self.wrapped = wrapped
        self.defaults = defaults
        self.onDisable = onDisable
        let stored = defaults.object(forKey: Self.defaultsKey) as? Bool
        self.enabled = OSAllocatedUnfairLock(initialState: stored ?? enabledByDefault)
    }

    public var isEnabled: Bool {
        enabled.withLock { $0 }
    }

    public func setEnabled(_ isEnabled: Bool) async {
        store(isEnabled)
        if !isEnabled {
            await onDisable()
        }
    }

    @discardableResult
    public func setEnabled(_ isEnabled: Bool) -> Task<Void, Never> {
        store(isEnabled)
        guard !isEnabled else { return Task {} }
        let onDisable = onDisable
        return Task { await onDisable() }
    }

    private func store(_ isEnabled: Bool) {
        enabled.withLock { $0 = isEnabled }
        defaults.set(isEnabled, forKey: Self.defaultsKey)
    }

    public func track(_ event: any AnalyticsEvent) {
        guard isEnabled else { return }
        wrapped.track(event)
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {
        guard isEnabled else { return }
        wrapped.setUserProperty(property)
    }
}
