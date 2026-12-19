import Foundation

public struct DebugReset: Sendable, Identifiable {
    public static let onboarding = "onboarding"

    public let id: String
    public let title: String
    public let reset: @Sendable () async -> Void

    public init(id: String, title: String, reset: @escaping @Sendable () async -> Void) {
        precondition(Self.isID(id), "DebugReset: id は [a-z][a-z0-9_]{0,51}（\(id)）")
        precondition(!DebugResets.sdk.contains(id) && id != "everything", "DebugReset: \(id) は SDK の消す項目の id")
        self.id = id
        self.title = title
        self.reset = reset
    }

    public static func isID(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-z][a-z0-9_]{0,51}/) != nil
    }
}

public enum DebugResets {
    public static let campaignCounts = "campaign.counts"
    public static let campaignSides = "campaign.sides"
    public static let campaignSet = "campaign.set"
    public static let entitlementCache = "entitlement.cache"
    public static let offers = "offers"
    public static let firstLaunch = "first_launch"
    public static let overrides = "overrides"

    public static let sdk = [campaignCounts, campaignSides, campaignSet, entitlementCache, offers, firstLaunch, overrides]

    public static func order(app: [String]) -> [String] {
        let onboarding = app.filter { $0 == DebugReset.onboarding }
        return onboarding + app.filter { $0 != DebugReset.onboarding } + sdk
    }

    public static func chain(_ id: String, registered: Set<String>) -> [String] {
        guard id == DebugReset.onboarding, registered.contains(id) else { return [id] }
        return [id, firstLaunch, campaignCounts]
    }
}

public struct DebugScenario: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let apply: @MainActor @Sendable (DebugScenarioContext) async -> Void

    public init(id: String, title: String, apply: @escaping @MainActor @Sendable (DebugScenarioContext) async -> Void) {
        precondition(Self.isID(id), "DebugScenario: id は [a-z][a-z0-9_-]{0,63}（\(id)）")
        self.id = id
        self.title = title
        self.apply = apply
    }

    public static func isID(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-z][a-z0-9_-]{0,63}/) != nil
    }
}

@MainActor
public final class DebugScenarioContext {
    private unowned let menu: DebugMenu

    init(menu: DebugMenu) {
        self.menu = menu
    }

    public func fixClock(at date: Date) {
        menu.changeClock(.set(at: date))
    }

    public func overrideEntitlement(_ override: DebugEntitlementOverride?) {
        menu.setEntitlement(override)
    }

    public func simulatePurchases(_ on: Bool) {
        menu.setPurchaseSimulation(on)
    }

    public func isolate() {
        menu.state.isIsolated = true
    }

    public func hideBanner() {
        menu.bannerHidden = true
    }
}
