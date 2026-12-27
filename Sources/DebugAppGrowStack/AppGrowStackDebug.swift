import AnalyticsCore
import AppEnvironment
import AppGrowStackCore
import CampaignCore
import ConfigCore
import DebugCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import SessionsCore

public enum AppGrowStackDebugLaunch {
    public static let keys = DebugLaunchKeys(openArgument: "-AppGrowStackDebug", scenarioArgument: "-AppGrowStackScenario",
                                             scenarioEnvironment: "APPGROWSTACK_SCENARIO", previewArgument: "-AppGrowStackPreview")

    public static var current: DebugLaunch {
        DebugLaunch.read(arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment, keys: keys)
    }
}

public struct AppGrowStackDebugEvent: AnalyticsEvent {
    public let name: String
    public let parameters: [String: AnalyticsValue]

    public init(_ event: DebugEvent) {
        name = event.name
        parameters = event.parameters.mapValues(AnalyticsValue.text)
    }

    public var kind: EventKind { .interaction }
    public var dedup: DedupScope { .always }
}

@MainActor
public final class AppGrowStackDebug: DebugConnection {
    public let stack: AppGrowStack
    public let records: DebugRecords
    public private(set) var purchases: AppGrowStackPurchases?
    public private(set) var campaignEngine: CampaignEngine?
    public private(set) var config: RemoteConfigValues?
    public private(set) var paywall: (any DebugPaywallPresenting)?
    public private(set) var offers: (any DebugOfferClearing)?
    public private(set) var sessions: AppSessions?
    public private(set) var catalog: (@Sendable () -> PurchaseCatalog)?
    private let defaults: UserDefaults
    public var tracker: (any AnalyticsClient)?
    private var refreshing: Task<Void, Never>?

    public init(stack: AppGrowStack, records: DebugRecords, defaults: UserDefaults = .standard) {
        self.stack = stack
        self.records = records
        self.defaults = defaults
    }

    public func connect(purchases: AppGrowStackPurchases?, catalog: (@Sendable () -> PurchaseCatalog)?, campaigns: CampaignEngine?,
                        config: RemoteConfigValues?, paywall: (any DebugPaywallPresenting)?, offers: (any DebugOfferClearing)?,
                        sessions: AppSessions?) {
        if let purchases { self.purchases = purchases }
        if let catalog { self.catalog = catalog }
        if let campaigns { campaignEngine = campaigns }
        if let config { self.config = config }
        if let paywall { self.paywall = paywall }
        if let offers { self.offers = offers }
        if let sessions { self.sessions = sessions }
    }

    public var reason: AppEnvironment.Reason { stack.app.environment.reason }
    public var marks: Set<String> { stack.segments.intersection(DebugVisibility.marks) }
    public var hasSessions: Bool { sessions != nil }
    public var asksForRefunds: Bool { SandboxPurchase.canBeRefunded && purchases != nil }
    public var isInternalDevice: Bool { AnalyticsInternalDevice.isInternal(defaults: defaults) }

    public func refresh() async {
        await stack.me.refresh(force: true)
        await purchases?.entitlements.refresh()
    }

    public func products() -> [String] {
        catalog.map { $0().iosProducts.sorted() } ?? []
    }

    public func sandboxPurchaseToRefund() async -> UInt64? {
        await SandboxPurchase.latestToRefund(SandboxPurchase.all())
    }

    public func experiments() -> [DebugExperiment] {
        (config?.session.experimentVariants ?? [:]).map { DebugExperiment(id: $0.key, variants: $0.value) }.sorted { $0.id < $1.id }
    }

    public func campaigns() -> [DebugCampaign] {
        (campaignEngine?.set?.campaigns ?? []).map {
            DebugCampaign(id: $0.id, type: $0.type.rawValue, status: $0.status, placement: $0.placement)
        }
    }

    public func present(campaign: String) async {
        _ = await campaignEngine?.presentForDebug(campaign: campaign)
    }

    public func placements() async -> [String] {
        if let paywall { return await paywall.debugPlacements() }
        return Array(Set((campaignEngine?.set?.campaigns ?? []).flatMap { $0.placements.isEmpty ? [$0.placement] : $0.placements })).sorted()
    }

    public func screens() async -> [String] {
        if let paywall { return await paywall.debugScreens() }
        return (campaignEngine?.set?.screens.keys).map { Array($0).sorted() } ?? []
    }

    public func present(placement: String) async {
        await paywall?.presentIgnoringConditions(placement: placement)
    }

    public func present(screen: String, placement: String) async {
        await paywall?.present(screen: screen, placement: placement)
    }

    public func explain(placement: String) async -> [DebugRow] {
        await paywall?.explain(placement: placement) ?? []
    }

    public func clearOffers(includingServer: Bool) async {
        await offers?.clearOfferWindows(includingServer: includingServer)
    }

    public func resetSDK(_ id: String) async {
        switch id {
        case DebugResets.campaignCounts: await campaignEngine?.resetState([.counts])
        case DebugResets.campaignSides: await campaignEngine?.resetState([.sides])
        case DebugResets.campaignSet: await campaignEngine?.resetState([.set])
        case DebugResets.entitlementCache: await purchases?.entitlements.forget()
        case DebugResets.offers: await offers?.clearOfferWindows(includingServer: !marks.isEmpty)
        case DebugResets.firstLaunch: FirstLaunch.reset(defaults: defaults)
        default: break
        }
    }

    public func renewInstall() {
        InstallID.reset(defaults: defaults)
        stack.forgetIdentity()
    }

    public func apply(_ overrides: DebugOverrides, readsOverrides: Bool, changed: DebugOverrideKind?) {
        let effective = readsOverrides ? overrides : .none
        stack.clock.offset = effective.clockOffset
        config?.preview = ConfigPreview(effective.experiments)
        guard changed == nil || changed == .entitlement || changed == .purchase, let entitlements = purchases?.entitlements else { return }
        let previous = refreshing
        refreshing = Task {
            await previous?.value
            await entitlements.refresh()
        }
    }

    public func settle() async {
        await refreshing?.value
    }

    public func setInternalDevice(_ on: Bool) {
        if on {
            AnalyticsInternalDevice.mark(sendingTo: tracker ?? NoopAnalytics(), defaults: defaults)
        } else {
            AnalyticsInternalDevice.reset(defaults: defaults)
        }
    }

    public func preview(_ url: URL) -> Bool {
        stack.handlePreview(url: url)
    }

    public func preview(payload: String) -> Bool {
        guard let encoded = payload.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://preview.invalid\(AppGrowStackPreviewLink.path)\(encoded)") else { return false }
        return stack.handlePreview(url: url)
    }

    public func claimOwner(_ url: URL) async -> Bool {
        await stack.claimOwner(url)
    }

    public func record(_ event: DebugEvent) {
        tracker?.track(AppGrowStackDebugEvent(event))
    }
}
