import AnalyticsBatchSink
import AnalyticsCore
import AppEnvironment
import AppGrowStackCore
import CampaignCore
import ConfigCore
import DebugCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import RulesCore
import SessionsCore

extension AppGrowStack {
    @MainActor
    public func debugMenu(resets: [DebugReset] = [], scenarios: [DebugScenario] = [],
                          store: any DebugOverrideStore = UserDefaultsDebugOverrideStore(), defaults: UserDefaults = .standard,
                          launch: DebugLaunch = AppGrowStackDebugLaunch.current, text: DebugText = .current,
                          terminate: @escaping @MainActor () -> Void = { exit(0) }) -> DebugMenu {
        let records = DebugRecords()
        let connection = AppGrowStackDebug(stack: self, records: records, defaults: defaults)
        let menu = DebugMenu(connection: connection, store: store, resets: resets, scenarios: scenarios, records: records, text: text,
                             deviceNow: { [clock] in clock.deviceNow() }, terminate: terminate)
        if launch != .none { Task { await menu.start(launch) } }
        return menu
    }
}

extension DebugMenu {
    public var appGrowStack: AppGrowStackDebug? { connection as? AppGrowStackDebug }

    public var entitlementOverriding: any EntitlementOverriding { DebugEntitlementOverriding(state: state) }

    public func purchasing(_ base: Purchasing) -> Purchasing {
        let state = state
        let box = DebugMenuBox(self)
        return Purchasing { context in DebugSimulatedPurchasing(base: base.make(context), state: state, box: box, now: context.now) }
    }

    public func connect(purchases: AppGrowStackPurchases? = nil, catalog: (@Sendable () -> PurchaseCatalog)? = nil,
                        campaigns: CampaignEngine? = nil, config: RemoteConfigValues? = nil, paywall: (any DebugPaywallPresenting)? = nil,
                        offers: (any DebugOfferClearing)? = nil, sessions: AppSessions? = nil) {
        guard let link = appGrowStack else { return }
        link.connect(purchases: purchases, catalog: catalog, campaigns: campaigns, config: config, paywall: paywall, offers: offers, sessions: sessions)
        link.apply(state.effective, readsOverrides: visibility.readsOverrides, changed: nil)
    }

    public func recording(_ client: any AnalyticsClient) -> any AnalyticsClient {
        let recorded = DebugRecordingAnalytics(base: client, state: state, records: records)
        appGrowStack?.tracker = recorded
        return recorded
    }

    public var envelopeDebug: @Sendable () -> EnvelopeDebug? {
        let state = state
        return { state.envelope.map { EnvelopeDebug(kinds: $0.kinds.map(\.rawValue), clockOffsetSeconds: $0.clockOffset) } }
    }

    public nonisolated static func server(_ fallback: AppGrowStackServer, environment: AppEnvironment = .current,
                                          store: any DebugOverrideStore = UserDefaultsDebugOverrideStore()) -> AppGrowStackServer {
        guard DebugBuildKind(environment.reason) == .development else { return fallback }
        switch store.overrides.source {
        case .staging?: return .staging
        case .local(let url)?: return .local(url)
        case nil: return fallback
        }
    }
}

public struct DebugEntitlementOverriding: EntitlementOverriding {
    let state: DebugOverridesState

    public init(state: DebugOverridesState) {
        self.state = state
    }

    public func entitlementOverride() -> EntitlementOverride? {
        guard let override = state.effective.entitlement else { return nil }
        let kind: EntitlementOverride.Kind = switch override.kind {
        case .premium: .premium
        case .free: .free
        case .expired: .expired
        }
        return EntitlementOverride(kind: kind, productID: override.productID)
    }
}

final class DebugMenuBox: @unchecked Sendable {
    weak var menu: DebugMenu?

    init(_ menu: DebugMenu) {
        self.menu = menu
    }
}

struct DebugSimulatedPurchasing: StorePurchasing {
    let base: any StorePurchasing
    let state: DebugOverridesState
    let box: DebugMenuBox
    let now: @Sendable () -> Date

    private var simulating: Bool { state.effective.purchaseSimulation }

    func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        try await base.offering(id)
    }

    func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        guard simulating, let menu = box.menu else { return await base.purchase(package, option: option) }
        switch await menu.askPurchase(productID: package.productID) {
        case .success:
            if package.plan != .consumable { await menu.setEntitlement(DebugEntitlementOverride(kind: .premium, productID: package.productID)) }
            return .purchased(StoreTransaction(store: .appStore, productID: package.productID, originalID: "debug-\(UUID().uuidString.lowercased())",
                                               purchasedAt: now(), environment: .xcode, signed: ""))
        case .cancelled: return .cancelled
        case .pending: return .pending
        case .failed: return .failed(.store(code: "debug"))
        }
    }

    func restore() async -> RestoreOutcome {
        guard simulating, let menu = box.menu else { return await base.restore() }
        switch await menu.askRestore() {
        case .found:
            let product = await MainActor.run { menu.overrides.entitlement?.productID ?? menu.connection.products().first }
            await menu.setEntitlement(DebugEntitlementOverride(kind: .premium, productID: product))
            return .restored([])
        case .nothing: return .nothingToRestore
        case .failed: return .failed(.store(code: "debug"))
        }
    }

    func currentTransactions() async -> [StoreTransaction] {
        await base.currentTransactions()
    }

    func unfinishedTransactions() async -> [StoreTransaction] {
        await base.unfinishedTransactions()
    }

    func latestTransaction(productID: String) async -> StoreTransaction? {
        await base.latestTransaction(productID: productID)
    }

    func accountID() async -> String? {
        await base.accountID()
    }

    func transactionUpdates() -> AsyncStream<StoreTransaction> {
        base.transactionUpdates()
    }

    func finish(_ transaction: StoreTransaction) async {
        await base.finish(transaction)
    }

    func storeEntitlement() async -> StoreEntitlement? {
        await base.storeEntitlement()
    }
}

struct DebugRecordingAnalytics: AnalyticsClient {
    let base: any AnalyticsClient
    let state: DebugOverridesState
    let records: DebugRecords

    func track(_ event: any AnalyticsEvent) {
        records.events.append(DebugLoggedEvent(name: event.name, at: event.occurredAt ?? Date(), props: event.parameters.mapValues(Self.json),
                                               debug: state.envelope != nil))
        guard !state.isIsolated else { return }
        base.track(event)
    }

    func setUserProperty(_ property: any AnalyticsUserProperty) {
        base.setUserProperty(property)
    }

    static func json(_ value: AnalyticsValue) -> JSONValue {
        switch value {
        case .text(let text): .string(text)
        case .count(let count): .int(count)
        case .number(let number): .double(number)
        case .flag(let flag): .bool(flag)
        }
    }
}
