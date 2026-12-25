import AnalyticsBatchSink
import AnalyticsCore
import AppEnvironment
import AppGrowStackCore
import CampaignAppGrowStack
import CampaignCore
import CampaignTesting
import DebugAppGrowStack
import DebugCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import PurchasesTesting
import RulesCore
import Testing

private let scriptHash = String(repeating: "A", count: 43) + "="

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

final class Tracked: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var names: [String] { lock.withLock { stored } }

    func track(_ event: any AnalyticsEvent) {
        lock.withLock { stored.append(event.debugLine) }
    }
}

struct CountingClient: AnalyticsClient {
    let tracked: Tracked
    func track(_ event: any AnalyticsEvent) { tracked.track(event) }
    func setUserProperty(_ property: any AnalyticsUserProperty) {}
}

struct AppOpen: AnalyticsEvent {
    var name: String { "app_open" }
    var parameters: [String: AnalyticsValue] { ["n": .count(1)] }
    var kind: EventKind { .outcome }
    var dedup: DedupScope { .always }
}

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let installID = "a1b2c3d4-0000-4000-8000-000000000001"
private let catalog = PurchaseCatalog(offerings: ["default": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual")]])
private let annual = PurchasePackage(id: "$rc_annual", offering: "default", productID: "app_premium_annual", plan: .annual, price: "¥6,000")

private func stack(_ reason: AppEnvironment.Reason, marks: Set<String>) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: installID, assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.4.0", build: "140", environment: AppEnvironment(reason: reason), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(personID: "uid:abc"), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"),
                 http: FakeHTTP(), meStore: MemoryAppGrowStackMeStore(saved: .init(segments: .init(value: .init(ids: marks.union(["paid"])), readAt: start))),
                 now: { start })
}

private let sha = String(repeating: "c", count: 64)
private let firstYear = CampaignTimedOffer(id: "annual_first_year", offering: "annual_offer", windowMinutes: 15)

private func paywallSet() -> Data {
    let campaign: [String: Any] = [
        "id": "onboarding-hard", "type": "screen", "status": "active", "placements": ["onboarding_end"], "layer": "onboarding-hard",
        "holdout": NSNull(), "review": ["review_by": "2026-12-26"], "screen": "paywall_main", "paywall": ["gate": "purchase", "close_button": "never"],
    ]
    let set: [String: Any] = [
        "schema_version": 1, "project": "gamification-app", "version": 1, "published_at": 1_765_000_000_000, "policy": [:], "targets": [:],
        "campaigns": [], "screen_campaigns": [campaign],
        "screens": ["paywall_main": ["sha256": sha, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip"]],
        "offerings": ["default": ["packages": [["id": "$rc_annual", "plan": "annual", "ios": "app_premium_annual"]]]],
        "entitlement": "premium", "placements": [:],
        "offers": [["id": "annual_first_year", "offering": "annual_offer", "window_minutes": 15]],
    ]
    return try! JSONSerialization.data(withJSONObject: set)
}

@MainActor
private final class StubScreens: CampaignScreenPresenting {
    let clock: any RemoteScreenClock = SystemRemoteScreenClock()
    var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var visibleResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var onShown: (@MainActor (RemoteScreenRequest) -> Void)?

    func hold(_ request: RemoteScreenRequest) async {}

    func present(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                 presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> RemoteScreenResult { .closed }

    func dropStale(keeping sha256s: Set<String>) {}

    func prefetch(_ screens: [RemoteScreenSpec]) async {}
}

@MainActor
private struct Harness {
    let stack: AppGrowStack
    let menu: DebugMenu
    let store: MemoryDebugOverrideStore
    let server: FakeEntitlementServer
    let fake: FakePurchasing
    let purchases: AppGrowStackPurchases
    let tracked: Tracked
    let defaults: UserDefaults

    init(_ reason: AppEnvironment.Reason, marks: Set<String> = [], saved: DebugOverrides = .none) {
        stack = DebugAppGrowStackTests.stackFor(reason, marks)
        store = MemoryDebugOverrideStore(saved)
        tracked = Tracked()
        defaults = UserDefaults(suiteName: "debug-appgrowstack-\(UUID().uuidString)")!
        let tracked = tracked
        menu = stack.debugMenu(store: store, defaults: defaults, launch: .none, text: DebugText(japanese: true), terminate: {})
        _ = menu.recording(CountingClient(tracked: tracked))
        server = FakeEntitlementServer(answer: ServerEntitlement(active: false, source: nil, productID: nil, state: .none, expiresAt: nil,
                                                                 willRenew: nil, grant: nil))
        fake = FakePurchasing(purchaseOutcome: .cancelled)
        let fake = fake
        let made = menu.purchasing(Purchasing { _ in fake })
        purchases = AppGrowStackPurchases(stack: stack, purchasing: made, store: MemoryEntitlementStore(), catalog: { catalog },
                                          overriding: menu.entitlementOverriding, server: server)
        menu.connect(purchases: purchases, catalog: { catalog })
    }

    func settle() async {
        await menu.appGrowStack?.settle()
    }

    func paywall() async -> (Paywall, OfferWindows, CampaignEngine) {
        let fetcher = FakeCampaignSetFetcher([.set(paywallSet(), etag: "\"v1\"")])
        let engine = CampaignEngine(fetcher: fetcher, storage: InMemoryCampaignStorage(),
                                    context: CampaignContext(appVersion: "3.4.0", build: "140", channel: "appstore", lang: "ja", region: "JP"),
                                    person: { "uid:abc" }, placements: [], record: { _ in }, clock: stack.campaignClock)
        await engine.refresh()
        let windows = stack.offerWindows(store: MemoryOfferWindowStore())
        let paywall = stack.paywall(runtime: CampaignRuntime(engine: engine, screens: StubScreens()), presenter: FakePaywallPresenter(),
                                    purchases: purchases, offerWindows: windows, bundled: { nil }, record: { _ in })
        menu.connect(campaigns: engine, paywall: paywall, offers: windows)
        return (paywall, windows, engine)
    }
}

@MainActor
struct DebugAppGrowStackTests {
    static func stackFor(_ reason: AppEnvironment.Reason, _ marks: Set<String>) -> AppGrowStack { stack(reason, marks: marks) }

    @Test func entitlementOverrideReachesTheResolver() async {
        let h = Harness(.testFlight, marks: ["internal_tester"])
        #expect(h.menu.canOverride)
        h.menu.setEntitlement(DebugEntitlementOverride(kind: .premium, productID: "app_premium_annual"))
        await h.settle()
        let answer = h.purchases.entitlements.current
        #expect(answer.isPremium && answer.source == .override && answer.plan == .annual)
        #expect(h.tracked.names.last == "debug_override_changed kind=entitlement value=premium:app_premium_annual")
        h.menu.setEntitlement(nil)
        await h.settle()
        #expect(h.purchases.entitlements.current.source != .override)
    }

    @Test func testFlightWithoutMarkIgnoresTheSavedOverrides() async {
        let h = Harness(.testFlight, saved: DebugOverrides(entitlement: .premium, clockOffset: 86_400))
        await h.purchases.entitlements.refresh()
        #expect(h.purchases.entitlements.current.source != .override)
        #expect(h.stack.clock.now() == start)
        #expect(h.menu.envelopeDebug() == nil)
    }

    @Test func clockOffsetMovesTheStackClockButNotTheDeviceTime() {
        let h = Harness(.simulator)
        h.menu.changeClock(.add(seconds: 259_200))
        #expect(h.stack.clock.now() == start.addingTimeInterval(259_200))
        #expect(h.stack.clock.deviceNow() == start)
        #expect(h.menu.envelopeDebug() == EnvelopeDebug(kinds: ["clock"], clockOffsetSeconds: 259_200))
        #expect(h.stack.campaignClock.now == start.addingTimeInterval(259_200))
    }

    @Test func savedClockIsUsedFromTheStart() {
        let h = Harness(.debugBuild, saved: DebugOverrides(clockOffset: 3600))
        #expect(h.stack.clock.now() == start.addingTimeInterval(3600))
    }

    @Test func simulatedPurchaseSkipsTheStoreAndOverrides() async {
        let h = Harness(.debugBuild)
        h.menu.setPurchaseSimulation(true)
        let menu = h.menu
        let answering = Task { @MainActor in
            while menu.question == nil { await Task.yield() }
            menu.answer(DebugPurchaseChoice.success.rawValue)
        }
        let outcome = await h.purchases.entitlements.purchase(annual)
        await answering.value
        guard case .purchased(let transaction) = outcome else { Issue.record("purchased でない: \(outcome)"); return }
        #expect(transaction.productID == "app_premium_annual")
        #expect(h.fake.purchases.isEmpty)
        await h.settle()
        #expect(h.purchases.entitlements.current.source == .override)
        #expect(h.menu.overrides.entitlement == DebugEntitlementOverride(kind: .premium, productID: "app_premium_annual"))
    }

    @Test func theDebugMenuPassesARefundAndTheAccountOfTheStore() async {
        let h = Harness(.debugBuild)
        let end = start.addingTimeInterval(3600)
        func period(_ revokedAt: Date?) -> StoreTransaction {
            StoreTransaction(store: .appStore, productID: "app_premium_annual", originalID: "t1", purchasedAt: start, expiresAt: end, revokedAt: revokedAt,
                             environment: .production, signed: "jws")
        }
        h.fake.accountID = "account"
        #expect(await h.purchases.purchasing.accountID() == "account")
        h.server.answer = nil
        h.fake.entitlement = StoreEntitlement(productID: "app_premium_annual", expiresAt: end)
        h.fake.transactions = [period(nil)]
        #expect(await h.purchases.entitlements.foreground().state == .active)
        h.fake.entitlement = nil
        h.fake.transactions = []
        h.menu.changeClock(.add(seconds: 3660))
        await h.settle()
        #expect(await h.purchases.entitlements.foreground().state == .grace)
        h.fake.latestTransactions = ["app_premium_annual": period(end)]
        #expect(await h.purchases.entitlements.foreground().state == .revoked)
    }

    @Test func simulatedRestoreNothing() async {
        let h = Harness(.debugBuild)
        h.menu.setPurchaseSimulation(true)
        let menu = h.menu
        let answering = Task { @MainActor in
            while menu.question == nil { await Task.yield() }
            menu.answer(DebugRestoreChoice.nothing.rawValue)
        }
        #expect(await h.purchases.entitlements.restore() == .nothingToRestore)
        await answering.value
        #expect(h.fake.restores == 0)
    }

    @Test func purchasesGoToTheStoreWithoutSimulation() async {
        let h = Harness(.debugBuild)
        #expect(await h.purchases.entitlements.purchase(annual) == .cancelled)
        #expect(h.fake.purchases.count == 1)
    }

    @Test func recordingMarksDebugEventsAndIsolationStopsSending() {
        let h = Harness(.debugBuild)
        let sent = Tracked()
        let client = h.menu.recording(CountingClient(tracked: sent))
        client.track(AppOpen())
        h.menu.setEntitlement(.free)
        client.track(AppOpen())
        h.menu.state.isIsolated = true
        client.track(AppOpen())
        #expect(sent.names == ["app_open n=1", "debug_override_changed kind=entitlement value=free", "app_open n=1"])
        #expect(h.menu.records.events.recent.map(\.name) == ["app_open", "app_open", "debug_override_changed", "app_open"])
        #expect(h.menu.records.events.recent.map(\.debug) == [true, true, true, false])
    }

    @Test func boardsAndExport() async throws {
        let h = Harness(.testFlight, marks: ["internal_owner"])
        let state = await h.menu.board(DebugItemID.boardState)
        #expect(state.contains(DebugRow("install_id", installID)))
        #expect(state.contains(DebugRow("person_id", "uid:abc")))
        #expect(state.contains(DebugRow("marks", "internal_owner")))
        #expect(state.first == DebugRow("build", "test (testflight)"))
        let entitlement = await h.menu.board(DebugItemID.boardEntitlement)
        #expect(entitlement.first?.label == "source")
        let text = await h.menu.exportText()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(object["sdk"] as? String == "swift-app-sdk/\(AppGrowStackSDK.version)")
        #expect((object["ids"] as? [String: Any])?["person_id"] as? String == "uid:abc")
        #expect((object["build"] as? [String: Any])?["reason"] as? String == "testflight")
        #expect(object["marks"] as? [String] == ["internal_owner"])
        #expect(h.menu.connection.products() == ["app_premium_annual"])
    }

    @Test func resetsReachTheSDK() async {
        let h = Harness(.debugBuild)
        FirstLaunch.recordLaunch(sendingTo: NoopAnalytics(), defaults: h.defaults)
        #expect(FirstLaunch.daysSince(defaults: h.defaults, now: Date().addingTimeInterval(86_400)) == 1)
        await h.menu.reset(DebugResets.firstLaunch)
        #expect(FirstLaunch.daysSince(defaults: h.defaults, now: Date().addingTimeInterval(86_400)) == 0)
        _ = InstallID.current(defaults: h.defaults)
        await h.menu.resetEverything()
        #expect(h.defaults.string(forKey: "analytics.installID") == nil)
        #expect(h.stack.person() == installID)
    }

    @Test func internalDeviceToggle() {
        let h = Harness(.appStore, marks: ["internal_tester"])
        h.menu.setInternalDevice(true)
        #expect(AnalyticsInternalDevice.isInternal(defaults: h.defaults))
        #expect(h.tracked.names.contains { $0.hasPrefix("internal_device") })
        h.menu.setInternalDevice(false)
        #expect(!AnalyticsInternalDevice.isInternal(defaults: h.defaults))
    }

    @Test func serverSourceOnlyInDevelopmentBuilds() {
        let store = MemoryDebugOverrideStore(DebugOverrides(source: .staging))
        #expect(DebugMenu.server(.production, environment: AppEnvironment(reason: .debugBuild), store: store) == .staging)
        #expect(DebugMenu.server(.production, environment: AppEnvironment(reason: .testFlight), store: store) == .production)
        let local = MemoryDebugOverrideStore(DebugOverrides(source: .local(URL(string: "http://127.0.0.1:8787")!)))
        #expect(DebugMenu.server(.production, environment: AppEnvironment(reason: .simulator), store: local)
            == .local(URL(string: "http://127.0.0.1:8787")!))
    }

    @Test func thePaywallExplainsAPlacementWithDebugRows() async {
        let h = Harness(.simulator)
        _ = await h.paywall()
        #expect(await h.menu.connection.placements() == ["onboarding_end"])
        #expect(await h.menu.connection.screens() == ["paywall_main"])
        let rows = await h.menu.connection.explain(placement: "onboarding_end")
        #expect(rows.contains(DebugRow("campaign", "onboarding-hard")))
        #expect(rows.contains(DebugRow("gate", "purchase")))
        #expect(rows.contains(DebugRow("close_button", "hidden")))
        #expect(await h.menu.board(DebugItemID.boardExplain).contains(DebugRow("onboarding_end · gate", "purchase")))
    }

    @Test func movingTheMenuClockMovesTheOfferWindows() async {
        let h = Harness(.simulator)
        let (_, windows, _) = await h.paywall()
        await windows.start(firstYear)
        #expect(await windows.debugOfferWindows() == [DebugOfferWindow(id: "annual_first_year", state: .open, startedAt: start,
                                                                       endsAt: start.addingTimeInterval(900), synced: false)])
        h.menu.changeClock(.add(seconds: 600))
        #expect(windows.window("annual_first_year")?.state == .open)
        h.menu.changeClock(.add(seconds: 360))
        #expect(await windows.debugOfferWindows().map(\.state) == [.expired])
        #expect(await h.menu.board(DebugItemID.boardOffers).first?.value.hasPrefix("expired") == true)
        await h.menu.connection.clearOffers(includingServer: false)
        #expect(windows.all.isEmpty)
    }

    @Test func launchKeys() {
        let launch = DebugLaunch.read(arguments: ["app", "-AppGrowStackScenario", "offer_step"], environment: [:], keys: AppGrowStackDebugLaunch.keys)
        #expect(launch.scenario == "offer_step")
        #expect(DebugLaunch.read(arguments: [], environment: ["APPGROWSTACK_SCENARIO": "day_3"], keys: AppGrowStackDebugLaunch.keys).scenario == "day_3")
    }
}
