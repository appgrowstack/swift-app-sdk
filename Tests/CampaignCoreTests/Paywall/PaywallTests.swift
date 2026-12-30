@testable import CampaignCore
import CampaignTesting
import Foundation
import PurchasesCore
import PurchasesTesting
import RulesCore
import Testing

private let sha = String(repeating: "c", count: 64)

private func screenCampaign(_ id: String, placements: [String], screen: String? = nil, flow: [String: Any]? = nil, paywall: [String: Any]? = nil,
                            extra: [String: Any] = [:]) -> [String: Any] {
    var campaign: [String: Any] = [
        "id": id, "type": "screen", "status": "active", "placements": placements, "layer": id, "holdout": NSNull(),
        "review": ["review_by": "2026-12-26"],
    ]
    if let screen { campaign["screen"] = screen }
    if let flow { campaign["flow"] = flow }
    if let paywall { campaign["paywall"] = paywall }
    for (key, value) in extra { campaign[key] = value }
    return campaign
}

nonisolated(unsafe) private let offerFlow: [String: Any] = [
    "start": "envelope",
    "steps": [
        "envelope": ["screen": "offer_envelope", "next": ["open": "offer", "close": "end"]],
        "offer": ["screen": "annual_offer", "offering": "annual_offer", "offer": "annual_first_year",
                  "next": ["close": "confirm", "purchased": "end", "restored": "end"]],
        "confirm": ["screen": "offer_confirm", "next": ["back": "offer", "close": "end"]],
    ],
]

private func paywallSet(_ campaigns: [[String: Any]], placements: [String: Any] = [:], pricing: [String: Any] = ["tiers": [[String: Any]]()]) -> Data {
    Fixture.set([], extra: [
        "screen_campaigns": campaigns,
        "screens": [
            "paywall_main": ["sha256": sha, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip"],
            "offer_envelope": ["sha256": sha, "script_sha256": scriptHash, "kind": "fullscreen", "fallback": "skip"],
            "annual_offer": ["sha256": sha, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip"],
            "offer_confirm": ["sha256": sha, "script_sha256": scriptHash, "kind": "sheet", "fallback": "skip"],
        ],
        "offerings": [
            "default": ["packages": [["id": "$rc_annual", "plan": "annual", "ios": "app_annual"]]],
            "annual_offer": ["packages": [["id": "$rc_annual", "plan": "annual", "ios": "app_annual_offer"]]],
        ],
        "entitlement": "premium",
        "legal": ["terms": "https://example.com/terms", "privacy": "https://example.com/privacy"],
        "placements": placements,
        "pricing": pricing,
        "offers": [["id": "annual_first_year", "offering": "annual_offer", "window_minutes": 15, "store_offer": ["ios": "first_year"]]],
    ])
}

nonisolated(unsafe) private let hardWithFollowUp = [
    screenCampaign("onboarding-hard", placements: ["onboarding_end"], screen: "paywall_main",
                   paywall: ["gate": "purchase", "close_button": "if_follow_up"]),
    screenCampaign("offer-after-decline", placements: ["after_decline"], flow: offerFlow,
                   extra: ["signal_where": ["prop": "placement", "in": ["onboarding_end"]]]),
]

nonisolated(unsafe) private let plansThenConfirm = [
    screenCampaign("flow", placements: ["onboarding_end"], flow: ["start": "plans", "steps": [
        "plans": ["screen": "paywall_main", "next": ["confirm": "confirm", "close": "end"]],
        "confirm": ["screen": "offer_envelope", "next": ["close": "end"]],
    ]]),
]

private final class PaywallClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Fixture.start
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

@MainActor
private final class Leaving {
    weak var screens: FakeCampaignScreens?

    func leave() { screens?.changePerson() }
}

@MainActor
private final class PaywallHarness {
    let harness: Harness
    let presenter = FakePaywallPresenter()
    let purchasing = FakePurchasing(screens: ["default": [RemoteScreenProduct(packageID: "$rc_annual", productID: "app_annual", price: "¥6,000",
                                                                             period: .year)]])
    let server = FakeEntitlementServer()
    let windowServer = FakeOfferWindowServer()
    let sink = RecordingRemoteScreenSink()
    let clock = PaywallClock()
    let entitlements: EntitlementResolver
    let windows: OfferWindows
    var bundled: Data?

    init(signingKeys: [SigningKey] = [], params: CampaignParams = .none) {
        harness = Harness(fetcher: FakeCampaignSetFetcher(signingKeys: signingKeys), params: params)
        entitlements = EntitlementResolver(purchasing: purchasing, server: server)
        let clock = clock
        windows = OfferWindows(server: windowServer, now: { clock.now })
    }

    func paywall(_ set: Data?, pricing: CampaignPricing = .none) async -> Paywall {
        if let set { await harness.load(set) }
        _ = await entitlements.refresh()
        let runtime = CampaignRuntime(engine: harness.engine, screens: FakeCampaignScreens(), pricing: pricing)
        let bundled = bundled
        let clock = clock
        return Paywall(runtime: runtime, presenter: presenter, purchasing: purchasing, entitlements: entitlements, offerWindows: windows,
                       bundled: { bundled }, appName: "ごほうび習慣", now: { clock.now }, record: sink.record)
    }

    func becomePremium() async {
        server.answer = ServerEntitlement(active: true, source: .store, productID: "app_annual", state: .active, expiresAt: nil, willRenew: true,
                                          grant: nil)
        _ = await entitlements.refresh()
    }

    func expectNoMinimal() async {
        for _ in 0..<500 where presenter.minimal == nil { await Task.yield() }
        #expect(presenter.minimal == nil)
        while let minimal = presenter.minimal, presenter.top?.how == .minimal {
            minimal.onEnd?(.entitled)
            await Task.yield()
        }
    }

    func waitShown(_ count: Int) async {
        for _ in 0..<2000 where presenter.shown.count < count { await Task.yield() }
    }

    func gate() -> [String: JSONValue]? {
        sink.events.last { $0.name == "paywall_gate_resolved" }?.props
    }

    func campaigns(_ name: String) -> [String] {
        harness.recorder.events(named: name).compactMap { $0.parameters["campaign"]?.json.string }
    }

    func declinedScreens() -> [String] {
        harness.recorder.events(named: "paywall_declined").compactMap { $0.parameters["screen"]?.json.string }
    }

    func steps() -> [String] {
        sink.events.filter { $0.name == "paywall_step_shown" }.map { event in
            let props = event.props
            return [props["flow_step"]?.string, props["from_step"]?.string, props["via"]?.string].map { $0 ?? "-" }.joined(separator: " ")
        }
    }
}

@MainActor
struct PaywallTests {
    @Test func anEntitledPersonSkipsThePaywallAndTheFeatureRuns() async {
        let box = PaywallHarness()
        box.server.answer = ServerEntitlement(active: true, source: .store, productID: "app_annual", state: .active, expiresAt: nil, willRenew: true, grant: nil)
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        #expect(await paywall.recommend("onboarding_end") == .entitled(.store))
        #expect(box.presenter.shown.isEmpty)
        #expect(box.gate()?["outcome"]?.string == "entitled")
        #expect(box.gate()?["feature_called"] == .bool(true))
    }

    @Test func aHardPaywallWithoutAFollowUpHasNoCloseButtonAndRunsTheFeatureOnlyAfterBuying() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([hardWithFollowUp[0]]))
        let preview = await paywall.presentationResult("onboarding_end")
        #expect(preview == PaywallPreview(shown: .campaign, campaign: "onboarding-hard", gate: .purchase, closeButton: false))
        var called = 0
        paywall.register("onboarding_end") { called += 1 }
        await box.waitShown(1)
        #expect(box.presenter.top?.closeButton == false)
        box.presenter.purchase(StoreTransaction(store: .appStore, productID: "app_annual", originalID: "o1", purchasedAt: box.clock.now,
                                                environment: .xcode, signed: "s"))
        for _ in 0..<2000 where called == 0 { await Task.yield() }
        #expect(called == 1)
        #expect(box.gate()?["outcome"]?.string == "purchased")
        #expect(box.presenter.openHandles.isEmpty)
    }

    @Test func closingAHardPaywallRunsTheFollowUpFlowAndComesBackWithTheOfferBanner() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        #expect(box.presenter.top?.closeButton == true)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(2)
        #expect(box.presenter.top?.flowStep == "envelope")
        #expect(box.presenter.openHandles.count == 2)
        box.presenter.end(.next("open"))
        await box.waitShown(3)
        #expect(box.presenter.top?.flowStep == "offer")
        #expect(box.windows.window("annual_first_year")?.state == .open)
        #expect(box.sink.names.contains("offer_window_started"))
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(4)
        #expect(box.presenter.top?.flowStep == "confirm")
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(5)
        #expect(box.presenter.top?.screen == "paywall_main")
        #expect(box.presenter.top?.how == .reopen)
        #expect(box.presenter.top?.offerBanner == true)
        #expect(box.presenter.top?.offer?.id == "annual_first_year")
        #expect(box.presenter.top?.offer?.state == .open)
        box.presenter.purchase(StoreTransaction(store: .appStore, productID: "app_annual", originalID: "o1", purchasedAt: box.clock.now,
                                                environment: .xcode, signed: "s"))
        #expect(await outcome.value == .purchased(productID: "app_annual"))
        #expect(box.steps() == ["envelope - -", "offer envelope open", "confirm offer close"])
        #expect(box.gate()?["feature_called"] == .bool(true))
    }

    @Test func aFlowIsCountedOnceAtItsFirstStepAndDismissedOnceAtItsEnd() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([screenCampaign("flow", placements: ["onboarding_end"], flow: offerFlow)]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("open"))
        await box.waitShown(2)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(3)
        box.presenter.end(.next("back"))
        await box.waitShown(4)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(5)
        box.presenter.end(.closed(.swipe))
        #expect(await outcome.value == .closed)
        #expect(box.harness.engine.history.campaigns["flow"]?.shownCount == 1)
        #expect(box.harness.count("campaign_shown") == 1)
        #expect(box.harness.recorder.events(named: "campaign_dismissed").map { $0.parameters["via"] } == [.string("swipe_down")])
    }

    @Test func eachStepExposesItsOwnParametersAndPriceWhenItIsShown() async {
        let box = ParamBox(["offer.screen": "annual_offer"])
        let calls = PricingCalls()
        let paywalls = PaywallHarness(params: box.params)
        let flow: [String: Any] = ["start": "envelope", "steps": [
            "envelope": ["screen": "offer_envelope", "next": ["open": "offer", "close": "end"]],
            "offer": ["screen": ["param": "offer.screen"], "next": ["close": "end", "purchased": "end", "restored": "end"]],
        ]]
        let set = paywallSet([screenCampaign("flow", placements: ["onboarding_end"], flow: flow)], pricing: [
            "tiers": [["id": "t4800", "offering": "annual_offer"], ["id": "t6000", "offering": "default", "default": true]],
        ])
        let paywall = await paywalls.paywall(set, pricing: calls.pricing)
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await paywalls.waitShown(1)
        #expect(box.exposed.isEmpty)
        #expect(calls.exposed.isEmpty)
        paywalls.presenter.end(.next("open"))
        await paywalls.waitShown(2)
        paywalls.presenter.end(.closed(.closeButton))
        _ = await outcome.value
        #expect(box.exposed == ["offer.screen"])
        #expect(calls.exposed == ["t4800"])
    }

    @Test func thePresentedTimesStartAtTheTap() async throws {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["onboarding_end"], screen: "paywall_main")]))
        box.presenter.openTakesMs = 200
        let tappedAt = ContinuousClock.now - .seconds(60)
        let outcome = Task { await paywall.recommend("onboarding_end", tappedAt: tappedAt) }
        await box.waitShown(1)
        box.presenter.end(.closed(.closeButton))
        _ = await outcome.value
        let presented = try #require(box.harness.recorder.events(named: "campaign_presented").first).parameters
        let register = try #require(presented["register_ms"]?.json.int)
        let decide = try #require(presented["decide_ms"]?.json.int)
        let shown = try #require(presented["presented_ms"]?.json.int)
        #expect((60_000..<61_000).contains(register))
        #expect((register...shown).contains(decide))
        #expect(shown - register >= 200)
    }

    @Test func aScreenShownFromTheDebugMenuRecordsNoCampaign() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let shown = Task { await paywall.present(screen: "paywall_main", placement: "locked") }
        await box.waitShown(1)
        box.presenter.end(.closed(.closeButton))
        await shown.value
        #expect(box.harness.recorder.names.filter { $0.hasPrefix("campaign_") } == [])
    }

    @Test func aScreenThatCannotOpenIsNotAScreenThePersonClosed() async {
        let box = PaywallHarness()
        box.presenter.refusesOpen = true
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["settings"], screen: "paywall_main")]))
        #expect(await paywall.recommend("settings") == .skipped)
        #expect(box.gate()?["outcome"] == .string("skipped"))
        #expect(box.gate()?["feature_called"] == .bool(true))
        let opened = Task { await paywall.open("settings") }
        await box.waitShown(1)
        #expect(box.presenter.top?.how == .minimal)
        #expect(box.presenter.top?.closeButton == true)
        box.presenter.minimal?.close()
        #expect(await opened.value == .closed)
    }

    @Test(arguments: ["none", "purchase"]) func openingSaysThatNothingCouldBeShown(_ gate: String) async {
        let box = PaywallHarness()
        box.presenter.refusesOpen = true
        box.presenter.refusesMinimal = true
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["settings"], screen: "paywall_main", paywall: ["gate": gate])]))
        #expect(await paywall.open("settings") == .unavailable)
        #expect(await paywall.recommend("settings") == (gate == "none" ? .skipped : .closed))
        #expect(box.gate()?["feature_called"] == .bool(gate == "none"))
    }

    @Test func preparingMakesTheScreenThatOpeningShowsEvenWhenTheConditionsDoNotMatch() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([
            screenCampaign("limited", placements: ["settings"], screen: "paywall_main", extra: ["audience": ["fact": "days_since_first_seen", "gte": 900]]),
        ]))
        await paywall.prepare("settings")
        #expect((paywall.runtime.screens as? FakeCampaignScreens)?.held.map(\.screen.id) == ["paywall_main"])
    }

    @Test func preparingMakesNothingWhenOpeningShowsTheMinimalPaywall() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([
            screenCampaign("limited", placements: ["settings"], screen: "paywall_main", extra: ["audience": ["fact": "days_since_first_seen", "gte": 900]]),
        ], placements: ["settings": ["fallback_gate": "purchase"]]))
        await paywall.prepare("settings")
        #expect((paywall.runtime.screens as? FakeCampaignScreens)?.held.isEmpty == true)
    }

    @Test func preparingAFlowAsksForWhatItsFirstStepSells() async {
        let box = PaywallHarness()
        let flow: [String: Any] = ["start": "offer", "steps": ["offer": ["screen": "annual_offer", "offering": "annual_offer", "next": ["close": "end"]]]]
        let paywall = await box.paywall(paywallSet([screenCampaign("flow", placements: ["settings"], flow: flow)]))
        await paywall.prepare("settings")
        let held = (paywall.runtime.screens as? FakeCampaignScreens)?.held
        #expect(held?.map(\.screen.id) == ["annual_offer"])
        #expect(held?.map(\.offering) == ["annual_offer"])
    }

    @Test(arguments: ["none", "purchase"]) func becomingPremiumWhileTheScreenIsMadeShowsNoMinimalPaywall(_ gate: String) async {
        let box = PaywallHarness()
        box.presenter.refusesOpen = true
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["settings"], screen: "paywall_main", paywall: ["gate": gate])]))
        box.presenter.beforeOpening = {
            await box.becomePremium()
        }
        #expect(await paywall.open("settings") == .entitled(.store))
        #expect(box.presenter.shown.isEmpty)
    }

    @Test func becomingPremiumWhileTheScreenIsMadeClosesItWhenItOpens() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["settings"], screen: "paywall_main")]))
        box.presenter.beforeOpening = {
            await box.becomePremium()
            try? await Task.sleep(for: Paywall.entitledSettle * 2)
        }
        #expect(await paywall.open("settings") == .entitled(.store))
        #expect(box.presenter.openHandles.isEmpty)
    }

    @Test func aPaywallForPremiumPeopleStaysOpenWhenTheirEntitlementIsReadAgain() async {
        let box = PaywallHarness()
        await box.becomePremium()
        let paywall = await box.paywall(paywallSet([screenCampaign("upgrade", placements: ["subscriber_monthly"], screen: "paywall_main")]))
        let outcome = Task { await paywall.open("subscriber_monthly") }
        await box.waitShown(1)
        _ = await box.entitlements.refresh(force: true)
        try? await Task.sleep(for: Paywall.entitledSettle * 2)
        #expect(box.presenter.openHandles.count == 1)
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
    }

    @Test(arguments: [true, false]) func theMinimalPaywallThatOpeningShowsCanAlwaysBeClosed(_ hasCampaign: Bool) async {
        let box = PaywallHarness()
        box.presenter.refusesOpen = true
        let hard = screenCampaign("hard", placements: ["settings"], screen: "paywall_main", paywall: ["gate": "purchase", "close_button": "never"])
        let paywall = await box.paywall(paywallSet(hasCampaign ? [hard] : [], placements: ["settings": ["fallback_gate": "purchase"]]))
        let outcome = Task { await paywall.open("settings") }
        await box.waitShown(1)
        #expect(box.presenter.minimal?.closable == true)
        #expect(await paywall.open("settings") == .unavailable)
        box.presenter.minimal?.close()
        #expect(await outcome.value == .closed)
    }

    @Test func aLaterStepThatCannotOpenAnswersClosed() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([screenCampaign("flow", placements: ["settings"], flow: offerFlow)]))
        let outcome = Task { await paywall.open("settings") }
        await box.waitShown(1)
        box.presenter.refusesOpen = true
        box.presenter.end(.next("open"))
        #expect(await outcome.value == .closed)
        #expect(box.presenter.minimal == nil)
        #expect(box.sink.names.filter { $0 == "paywall_gate_resolved" }.count == 1)
    }

    @Test func everyPaywallThatOpeningTriesIsRecorded() async {
        let box = PaywallHarness()
        box.presenter.refusesOpen = true
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["settings"], screen: "paywall_main")]))
        let outcome = Task { await paywall.open("settings") }
        await box.waitShown(1)
        box.presenter.minimal?.close()
        #expect(await outcome.value == .closed)
        #expect(box.sink.events.filter { $0.name == "paywall_gate_resolved" }.map { $0.props["outcome"]?.string } == ["skipped", "closed"])
    }

    @Test func theOfferBannerOpensTheOfferStepAgainWhileTheWindowIsOpen() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let offer = CampaignTimedOffer(id: "annual_first_year", offering: "annual_offer", windowMinutes: 15)
        await box.windows.start(offer)
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.openOffer)
        await box.waitShown(2)
        #expect(box.presenter.top?.flowStep == "offer")
        #expect(box.steps().last == "offer - banner")
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(3)
        #expect(box.presenter.top?.flowStep == "confirm")
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(4)
        #expect(box.presenter.top?.screen == "paywall_main")
        box.presenter.end(.restored)
        #expect(await outcome.value == .restored)
    }

    @Test func buyingFromTheOfferBannerCompletesTheOffersCampaignOnce() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(2)
        box.presenter.end(.next("open"))
        await box.waitShown(3)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(4)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(5)
        box.presenter.end(.openOffer)
        await box.waitShown(6)
        #expect(box.steps().last == "offer - banner")
        box.presenter.end(.purchased)
        #expect(await outcome.value == .purchased(productID: nil))
        #expect(box.campaigns("campaign_action_completed") == ["offer-after-decline"])
        #expect(box.campaigns("campaign_shown") == ["onboarding-hard", "offer-after-decline"])
        #expect(box.campaigns("campaign_dismissed") == ["offer-after-decline", "onboarding-hard"])
    }

    @Test func closingTheOfferOpenedFromTheBannerIsNotCountedAgain() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        await box.windows.start(CampaignTimedOffer(id: "annual_first_year", offering: "annual_offer", windowMinutes: 15))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.openOffer)
        await box.waitShown(2)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(3)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(4)
        box.presenter.end(.purchased)
        _ = await outcome.value
        #expect(box.campaigns("campaign_dismissed") == [])
        #expect(box.campaigns("campaign_action_completed") == ["onboarding-hard"])
    }

    @Test func leavingAFlowOnTheScreenAfterItsPaywallDeclinesThePaywallOnceAndRunsTheFollowUp() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(plansThenConfirm + [
            screenCampaign("offer-after-decline", placements: ["after_decline"], screen: "annual_offer",
                           extra: ["signal_where": ["prop": "screen", "in": ["paywall_main"]]]),
        ]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("confirm"))
        await box.waitShown(2)
        #expect(box.presenter.ended == ["paywall_main"])
        #expect(box.harness.count("paywall_declined") == 0)
        box.presenter.end(.closed(.action))
        await box.waitShown(3)
        #expect(box.presenter.top?.screen == "annual_offer")
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
        #expect(box.declinedScreens() == ["paywall_main"])
        #expect(box.presenter.ended.filter { $0 == "paywall_main" }.count == 1)
        #expect(box.presenter.openHandles == [])
        #expect(box.campaigns("campaign_dismissed").last == "offer-after-decline")
    }

    @Test func closingTheOfferAfterASoftPaywallLeavesNoScreenOpen() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([
            screenCampaign("soft", placements: ["feature_locked"], screen: "paywall_main"),
            screenCampaign("offer-after-decline", placements: ["after_decline"], screen: "annual_offer",
                           extra: ["signal_where": ["prop": "screen", "in": ["paywall_main"]]]),
        ]))
        let outcome = Task { await paywall.recommend("feature_locked") }
        await box.waitShown(1)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(2)
        #expect(box.presenter.top?.screen == "annual_offer")
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
        #expect(box.presenter.openHandles == [])
        #expect(box.campaigns("campaign_dismissed") == ["soft", "offer-after-decline"])
    }

    @Test func closingTheOfferAfterTheAppsOwnPaywallLeavesNoScreenOpen() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([
            screenCampaign("offer-after-decline", placements: ["after_decline"], screen: "annual_offer"),
        ]))
        let reported = Task {
            await paywall.reportClosed(CampaignPaywallClose(placement: "feature_locked", campaign: "", screen: "own", outcome: .declined,
                                                            seconds: 5, via: .closeButton))
        }
        await box.waitShown(1)
        box.presenter.end(.closed(.closeButton))
        await reported.value
        #expect(box.presenter.openHandles == [])
        #expect(box.campaigns("campaign_dismissed") == ["offer-after-decline"])
    }

    @Test func eachPaywallOfAFlowIsDeclinedOnce() async {
        let box = PaywallHarness()
        let flow: [String: Any] = ["start": "plans", "steps": [
            "plans": ["screen": "paywall_main", "next": ["other": "yearly", "close": "end"]],
            "yearly": ["screen": "annual_offer", "next": ["confirm": "confirm", "close": "end"]],
            "confirm": ["screen": "offer_envelope", "next": ["close": "end"]],
        ]]
        let paywall = await box.paywall(paywallSet([screenCampaign("flow", placements: ["onboarding_end"], flow: flow)]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("other"))
        await box.waitShown(2)
        box.presenter.end(.next("confirm"))
        await box.waitShown(3)
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
        #expect(box.declinedScreens() == ["paywall_main", "annual_offer"])
    }

    @Test func aPaywallUnderASheetIsDeclinedWhenTheSheetEndsTheFlow() async {
        let box = PaywallHarness()
        let flow: [String: Any] = ["start": "plans", "steps": [
            "plans": ["screen": "paywall_main", "next": ["confirm": "confirm", "close": "end"]],
            "confirm": ["screen": "offer_confirm", "next": ["back": "plans", "close": "end"]],
        ]]
        let paywall = await box.paywall(paywallSet([screenCampaign("flow", placements: ["onboarding_end"], flow: flow)]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("confirm"))
        await box.waitShown(2)
        box.presenter.end(.next("back"))
        await box.waitShown(3)
        box.presenter.end(.next("confirm"))
        await box.waitShown(4)
        box.presenter.end(.closed(.swipe))
        #expect(await outcome.value == .closed)
        #expect(box.declinedScreens() == ["paywall_main"])
    }

    private func expectNothingFollows(_ box: PaywallHarness, _ outcome: Task<PaywallOutcome, Never>, shown: Int, declined: [String] = [],
                                      dismissed: [String] = []) async {
        await box.waitShown(shown + 1)
        #expect(box.presenter.shown.count == shown)
        #expect(box.presenter.openHandles.isEmpty)
        while !box.presenter.openHandles.isEmpty {
            box.presenter.end(.restored)
            await Task.yield()
        }
        #expect(await outcome.value == .closed)
        #expect(box.declinedScreens() == declined)
        #expect(box.campaigns("campaign_dismissed") == dismissed)
        #expect(box.gate()?["feature_called"] == .bool(false))
    }

    @Test func aPaywallRemovedByTheAppShowsNoFollowUp() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.appRemoves(box.presenter.openHandles)
        await expectNothingFollows(box, outcome, shown: 1)
    }

    @Test(arguments: [true, false]) func aFollowUpRemovedByTheAppDoesNotBringThePaywallBack(_ withThePaywall: Bool) async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.closed(.closeButton))
        await box.waitShown(2)
        let handles = box.presenter.openHandles
        box.presenter.appRemoves(withThePaywall ? handles : [handles[1]])
        await expectNothingFollows(box, outcome, shown: 2, declined: ["paywall_main"], dismissed: ["onboarding-hard"])
    }

    @Test(arguments: [true, false]) func anOfferFromTheBannerRemovedByTheAppDoesNotBringThePaywallBack(_ withThePaywall: Bool) async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        await box.windows.start(CampaignTimedOffer(id: "annual_first_year", offering: "annual_offer", windowMinutes: 15))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.openOffer)
        await box.waitShown(2)
        let handles = box.presenter.openHandles
        box.presenter.appRemoves(withThePaywall ? handles : [handles[1]])
        await expectNothingFollows(box, outcome, shown: 2)
    }

    @Test(arguments: [PaywallStepEnd.closed(.action), .next("back")])
    func aFlowRemovedByTheAppShowsNoOtherStep(_ end: PaywallStepEnd) async {
        let box = PaywallHarness()
        let flow: [String: Any] = ["start": "plans", "steps": [
            "plans": ["screen": "paywall_main", "next": ["confirm": "confirm", "close": "end"]],
            "confirm": ["screen": "offer_confirm", "next": ["back": "plans", "close": "plans"]],
        ]]
        let paywall = await box.paywall(paywallSet([
            screenCampaign("flow", placements: ["onboarding_end"], flow: flow, paywall: ["gate": "purchase", "close_button": "always"]),
        ], placements: ["onboarding_end": ["fallback_gate": "purchase"]]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("confirm"))
        await box.waitShown(2)
        box.presenter.appRemoves(box.presenter.openHandles, end: end)
        await expectNothingFollows(box, outcome, shown: 2)
    }

    @Test func aPurchaseThatEndsAfterTheRemovalIsStillAPurchase() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.onPurchased?(StoreTransaction(store: .appStore, productID: "app_annual", originalID: "o1", purchasedAt: box.clock.now,
                                                    environment: .xcode, signed: "s"))
        box.presenter.appRemoves(box.presenter.openHandles, end: .purchased)
        #expect(await outcome.value == .purchased(productID: "app_annual"))
        #expect(box.gate()?["feature_called"] == .bool(true))
        #expect(box.presenter.openHandles.isEmpty)
    }

    @Test func aHardPaywallMadeForAPersonClosesWithThemWithoutCallingTheFeature() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp, placements: ["onboarding_end": ["fallback_gate": "purchase"]]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.personLeaves(box.presenter.openHandles)
        await box.expectNoMinimal()
        #expect(await outcome.value == .closed)
        #expect(box.presenter.shown.count == 1)
        #expect(box.presenter.openHandles.isEmpty)
        #expect(box.presenter.minimal == nil)
        #expect(box.campaigns("campaign_shown") == ["onboarding-hard"])
        #expect(box.campaigns("campaign_dismissed") == [])
        #expect(box.declinedScreens() == [])
        #expect(box.gate()?["feature_called"] == .bool(false))
    }

    @Test func aStepMadeForThePersonWhoLeftIsNotReplacedByTheMinimalPaywall() async {
        let box = PaywallHarness()
        let flow: [String: Any] = ["start": "plans", "steps": [
            "plans": ["screen": "paywall_main", "next": ["confirm": "confirm", "close": "end"]],
            "confirm": ["screen": "offer_confirm", "next": ["back": "plans", "close": "end"]],
        ]]
        let paywall = await box.paywall(paywallSet([
            screenCampaign("flow", placements: ["onboarding_end"], flow: flow, paywall: ["gate": "purchase", "close_button": "never"]),
        ], placements: ["onboarding_end": ["fallback_gate": "purchase"]]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("confirm"))
        await box.waitShown(2)
        let handles = box.presenter.openHandles
        #expect(handles.count == 2)
        box.presenter.personLeaves([handles[0]])
        #expect(box.presenter.openHandles == handles)
        box.presenter.end(.next("back"))
        #expect(await outcome.value == .closed)
        #expect(box.presenter.openHandles.isEmpty)
        #expect(box.presenter.minimal == nil)
        #expect(box.campaigns("campaign_dismissed") == [])
        #expect(box.gate()?["feature_called"] == .bool(false))
    }

    @Test func aPaywallWhosePersonLeftBeforeItOpenedIsNotReplacedByTheMinimalPaywall() async {
        let box = PaywallHarness()
        box.presenter.refusesOpen = true
        let set = Fixture.set([], extra: [
            "screen_campaigns": [screenCampaign("hard", placements: ["onboarding_end"], screen: "composed", paywall: ["gate": "purchase"])],
            "screens": ["composed": ["sha256": sha, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip", "facts": ["count"],
                                     "surface": ["task": "plan", "send": ["count"]]]],
            "placements": ["onboarding_end": ["fallback_gate": "purchase"]],
        ])
        let leaving = Leaving()
        let paywall = await box.paywall(set, pricing: CampaignPricing(personTier: { nil }, assignmentSource: { nil }, storefront: {
            await leaving.leave()
            return "JPN"
        }, refresh: { _ in }, exposed: { _ in }))
        leaving.screens = paywall.runtime.screens as? FakeCampaignScreens
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.expectNoMinimal()
        #expect(await outcome.value == .closed)
        #expect(leaving.screens?.personTurn == 1)
        #expect(box.presenter.minimal == nil)
        #expect(box.gate()?["feature_called"] == .bool(false))
    }

    @Test func buyingLaterInAFlowDeclinesNoPaywall() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(plansThenConfirm))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.end(.next("confirm"))
        await box.waitShown(2)
        box.presenter.end(.purchased)
        #expect(await outcome.value == .purchased(productID: nil))
        #expect(box.declinedScreens() == [])
    }

    @Test func aStepThatReplacesAnotherReportsItsOwnTimes() async throws {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(plansThenConfirm))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.presenter.openTakesMs = 100
        box.presenter.end(.next("confirm"))
        for _ in 0..<200 where box.harness.count("campaign_presented") < 2 { try await Task.sleep(for: .milliseconds(10)) }
        box.presenter.end(.closed(.closeButton))
        _ = await outcome.value
        let presented = try #require(box.harness.recorder.events(named: "campaign_presented").last).parameters
        let ready = try #require(presented["ready_ms"]?.json.int)
        let present = try #require(presented["present_ms"]?.json.int)
        let shown = try #require(presented["presented_ms"]?.json.int)
        #expect(ready >= 100)
        #expect((ready...shown).contains(present))
    }

    @Test func aSoftPaywallClosedRunsTheFeature() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([screenCampaign("soft", placements: ["feature_locked"], screen: "paywall_main")]))
        var called = 0
        paywall.register("feature_locked") { called += 1 }
        await box.waitShown(1)
        #expect(box.presenter.top?.closeButton == true)
        box.presenter.end(.closed(.closeButton))
        for _ in 0..<2000 where called == 0 { await Task.yield() }
        #expect(called == 1)
        #expect(box.gate()?["outcome"]?.string == "closed")
    }

    @Test func openingByTapShowsAClosablePaywallWhereRecommendingSkips() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([], placements: ["settings": ["fallback_gate": "none"]]))
        #expect(await paywall.recommend("settings") == .skipped)
        #expect(box.presenter.shown.isEmpty)
        let outcome = Task { await paywall.open("settings") }
        await box.waitShown(1)
        #expect(box.presenter.top?.how == .minimal)
        #expect(box.presenter.minimal?.closable == true)
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
    }

    @Test func openingByTapShowsTheCampaignOfThePlacement() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([screenCampaign("settings-soft", placements: ["settings"], screen: "paywall_main")]))
        let outcome = Task { await paywall.open("settings") }
        await box.waitShown(1)
        #expect(box.presenter.top?.how != .minimal)
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
    }

    @Test func withoutACampaignTheFallbackGateDecides() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([], placements: ["settings": ["fallback_gate": "none"],
                                                                     "onboarding_end": ["fallback_gate": "purchase"]]))
        #expect(await paywall.recommend("settings") == .skipped)
        #expect(box.presenter.shown.isEmpty)
        #expect(await paywall.presentationResult("onboarding_end") == PaywallPreview(shown: .minimal, gate: .purchase, closeButton: false))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        #expect(box.presenter.top?.how == .minimal)
        let model = try? #require(box.presenter.minimal)
        await model?.load()
        #expect(model?.packages.map(\.productID) == ["app_annual"])
        #expect(model?.legal?.terms.absoluteString == "https://example.com/terms")
        if let package = model?.packages.first { await model?.purchase(package) }
        #expect(await outcome.value == .purchased(productID: "app_annual"))
    }

    @Test func theMinimalPaywallUsesTheLinksOfTheAppOnlyWhenTheSetHasNone() async throws {
        let own = CampaignLegal(terms: try #require(URL(string: "https://app.example/terms")),
                                privacy: try #require(URL(string: "https://app.example/privacy")))
        for (set, given, expected) in [(nil, own, "https://app.example/terms"), (nil, nil, nil),
                                       (paywallSet([]), own, "https://example.com/terms")] as [(Data?, CampaignLegal?, String?)] {
            let box = PaywallHarness()
            let paywall = await box.paywall(set)
            paywall.fallbackLegal = given
            let outcome = Task { await paywall.open("settings") }
            await box.waitShown(1)
            #expect(box.presenter.top?.how == .minimal)
            #expect(box.presenter.minimal?.legal?.terms.absoluteString == expected)
            box.presenter.minimal?.close()
            #expect(await outcome.value == .closed)
        }
    }

    @Test func theAppCanMakeTheMinimalPaywallClosableForAPlacement() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([], placements: ["settings": ["fallback_gate": "purchase"],
                                                                     "onboarding_end": ["fallback_gate": "purchase"]]))
        paywall.closableMinimalPlacements = ["settings"]
        #expect(await paywall.presentationResult("settings") == PaywallPreview(shown: .minimal, gate: .purchase, closeButton: true))
        #expect(await paywall.presentationResult("onboarding_end") == PaywallPreview(shown: .minimal, gate: .purchase, closeButton: false))
        var called = 0
        paywall.register("settings") { called += 1 }
        await box.waitShown(1)
        #expect(box.presenter.top?.closeButton == true)
        box.presenter.minimal?.close()
        for _ in 0..<2000 where box.gate() == nil { await Task.yield() }
        #expect(box.gate()?["outcome"]?.string == "closed")
        #expect(box.gate()?["feature_called"] == .bool(false))
        #expect(called == 0)
        #expect(box.presenter.openHandles.isEmpty)
    }

    @Test func theMinimalPaywallIgnoresCloseUnlessTheAppAllowsIt() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([], placements: ["onboarding_end": ["fallback_gate": "purchase"]]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        #expect(box.presenter.top?.closeButton == false)
        box.presenter.minimal?.close()
        for _ in 0..<50 { await Task.yield() }
        #expect(box.presenter.openHandles.count == 1)
        box.presenter.end(.restored)
        #expect(await outcome.value == .restored)
    }

    @Test func theBundledFileIsUsedWhenNoSetWasEverRead() async throws {
        let box = PaywallHarness()
        let page = Data("<html>p</html>".utf8)
        let pageSHA = RemoteScreenBundles.sha256(page)
        var set = try #require(try JSONSerialization.jsonObject(with: paywallSet([hardWithFollowUp[0]], placements: [
            "onboarding_end": ["fallback_gate": "purchase"],
        ])) as? [String: Any])
        set["screens"] = ["paywall_main": ["sha256": pageSHA, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip"]]
        box.bundled = try JSONSerialization.data(withJSONObject: ["set": set, "bundles": [pageSHA: "<html>p</html>", sha: "bad"]])
        let paywall = await box.paywall(nil)
        #expect(await paywall.presentationResult("onboarding_end").shown == .bundled)
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        #expect(box.presenter.top?.screen == "paywall_main")
        #expect(box.presenter.top?.closeButton == false)
        #expect(box.presenter.seeded == [pageSHA: page])
        box.presenter.end(.purchased)
        #expect(await outcome.value == .purchased(productID: nil))
    }

    @Test func theFileWrittenByTheServerIsReadWithItsScreens() async throws {
        let signing = try #require(JSONValue.parse(Data(contentsOf: casesDirectory.appending(path: "signing/set.json")))?.object)
        let key = SigningKey(id: try #require(signing["key_id"]?.string), publicKey: try #require(Data(base64Encoded: signing["public_key"]?.string ?? "")))
        let box = PaywallHarness(signingKeys: [key])
        let file = try Data(contentsOf: casesDirectory.appending(path: "paywall/bundle-file/ios.json"))
        let html = try #require(JSONValue.parse(file)?.object?["bundles"]?.object)
        box.bundled = file
        let paywall = await box.paywall(nil)
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        #expect(html.count == 1)
        #expect(box.presenter.top?.screen == "paywall_end")
        #expect(box.presenter.seeded == html.mapValues { Data(($0.string ?? "").utf8) })
        box.presenter.end(.purchased)
        #expect(await outcome.value == .purchased(productID: nil))
    }

    @Test func aBundledFileWithAWrongSignatureIsNotUsed() async throws {
        let box = PaywallHarness(signingKeys: [SigningKey(id: "k1", publicKey: Data(repeating: 1, count: 32))])
        let set = try JSONSerialization.jsonObject(with: paywallSet([hardWithFollowUp[0]], placements: ["onboarding_end": ["fallback_gate": "purchase"]]))
        box.bundled = try JSONSerialization.data(withJSONObject: ["set": set, "bundles": [String: String]()])
        let paywall = await box.paywall(nil)
        #expect(await paywall.presentationResult("onboarding_end").shown == .nothing)
    }

    @Test func gettingTheEntitlementWhileShownClosesThePaywall() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet([hardWithFollowUp[0]]))
        let outcome = Task { await paywall.recommend("onboarding_end") }
        await box.waitShown(1)
        box.server.answer = ServerEntitlement(active: true, source: .grant, productID: nil, state: .active, expiresAt: nil, willRenew: nil, grant: nil)
        _ = await box.entitlements.refresh(force: true)
        #expect(await outcome.value == .entitled(.grant))
        #expect(box.presenter.openHandles.isEmpty)
    }

    @Test func theDebugMenuCanShowACampaignWithoutItsConditions() async {
        let box = PaywallHarness()
        box.server.answer = ServerEntitlement(active: true, source: .store, productID: "app_annual", state: .active, expiresAt: nil, willRenew: true, grant: nil)
        let paywall = await box.paywall(paywallSet(hardWithFollowUp))
        let outcome = Task { await paywall.presentUnconditionally("after_decline", campaign: "offer-after-decline") }
        await box.waitShown(1)
        #expect(box.presenter.top?.flowStep == "envelope")
        box.presenter.end(.closed(.closeButton))
        #expect(await outcome.value == .closed)
    }

    @Test func theDebugMenuCanShowAnyScreen() async {
        let box = PaywallHarness()
        let paywall = await box.paywall(paywallSet(hardWithFollowUp, placements: ["settings": ["fallback_gate": "none"]]))
        #expect(paywall.debugPlacements() == ["after_decline", "onboarding_end", "settings"])
        #expect(paywall.debugScreens() == ["annual_offer", "offer_confirm", "offer_envelope", "paywall_main"])
        let shown = Task { await paywall.present(screen: "offer_confirm", placement: "settings") }
        await box.waitShown(1)
        #expect(box.presenter.top?.screen == "offer_confirm")
        box.presenter.end(.closed(.closeButton))
        await shown.value
        #expect(box.presenter.openHandles.isEmpty)
    }
}

struct OfferWindowsTests {
    private let offer = CampaignTimedOffer(id: "annual_first_year", offering: "annual_offer", windowMinutes: 15)

    @Test func aWindowOpensOnTheDeviceFirstAndIsSentAgainAtTheNextSync() async {
        let server = FakeOfferWindowServer(reachable: false)
        let now = Fixture.start
        let windows = OfferWindows(server: server, now: { now })
        let opened = await windows.start(offer)
        #expect(opened?.endsAt == now.addingTimeInterval(900))
        #expect(windows.unsent == ["annual_first_year"])
        server.reachable = true
        await windows.sync()
        #expect(windows.unsent.isEmpty)
        #expect(server.stored.map(\.offerID) == ["annual_first_year"])
    }

    @Test func aPersonTheServerDoesNotKnowYetKeepsTheWindowOnTheDevice() async {
        let windows = OfferWindows(server: FakeOfferWindowServer(knowsPerson: false), now: { Fixture.start })
        await windows.start(offer)
        #expect(windows.window("annual_first_year")?.state == .open)
        #expect(windows.unsent == ["annual_first_year"])
    }

    @Test func theEarlierStartWinsAndWindowsFromOtherDevicesAreAdded() async {
        let earlier = OfferWindow(offerID: "annual_first_year", startedAt: Fixture.start.addingTimeInterval(-300),
                                  endsAt: Fixture.start.addingTimeInterval(600))
        let other = OfferWindow(offerID: "winter", startedAt: Fixture.start.addingTimeInterval(-60), endsAt: Fixture.start.addingTimeInterval(240))
        let windows = OfferWindows(server: FakeOfferWindowServer(windows: [earlier, other]), now: { Fixture.start })
        let opened = await windows.start(offer)
        #expect(opened?.startedAt == earlier.startedAt)
        await windows.sync()
        #expect(windows.all.map(\.offerID) == ["annual_first_year", "winter"])
    }

    @Test func buyingTheOfferingInsideTheWindowMarksItUsed() async {
        let server = FakeOfferWindowServer()
        let windows = OfferWindows(server: server, now: { Fixture.start.addingTimeInterval(60) })
        await windows.start(offer)
        let packages = [PurchaseCatalogPackage(id: "$rc_annual", plan: .annual, ios: "app_annual_offer", android: nil)]
        let other = StoreTransaction(store: .appStore, productID: "app_monthly", originalID: "o1", purchasedAt: Fixture.start.addingTimeInterval(60),
                                     environment: .xcode, signed: "s")
        #expect(await windows.use(offer, packages: packages, transaction: other)?.state == .open)
        let bought = StoreTransaction(store: .appStore, productID: "app_annual_offer", originalID: "o2",
                                      purchasedAt: Fixture.start.addingTimeInterval(60), environment: .xcode, signed: "s")
        #expect(await windows.use(offer, packages: packages, transaction: bought)?.state == .used)
        #expect(server.uses == ["annual_first_year"])
    }

    @Test func clearingForgetsTheDeviceAndAsksTheServer() async {
        let server = FakeOfferWindowServer()
        let store = MemoryOfferWindowStore()
        let windows = OfferWindows(server: server, store: store, now: { Fixture.start })
        await windows.start(offer)
        #expect(windows.unsent.isEmpty)
        await windows.clearOfferWindows(includingServer: true)
        #expect(windows.all.isEmpty)
        #expect(store.load() == OfferWindowSaved())
        #expect(server.clears == 1)
    }

    @Test func theDefaultsStoreKeepsWindowsBetweenLaunches() throws {
        let defaults = try #require(UserDefaults(suiteName: "offer-windows-\(UUID().uuidString)"))
        let store = UserDefaultsOfferWindowStore(defaults: defaults)
        let saved = OfferWindowSaved(windows: [OfferWindow(offerID: "a", startedAt: Fixture.start, endsAt: Fixture.start.addingTimeInterval(60))],
                                     unsent: ["a"])
        store.save(saved)
        #expect(UserDefaultsOfferWindowStore(defaults: defaults).load() == saved)
        store.save(OfferWindowSaved())
        #expect(defaults.data(forKey: UserDefaultsOfferWindowStore.key) == nil)
    }
}
