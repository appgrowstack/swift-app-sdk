import CampaignCore
import CampaignTesting
import Foundation
import Testing

private let shaA = String(repeating: "a", count: 64)
private let shaB = String(repeating: "b", count: 64)

nonisolated(unsafe) private let declineSet = Fixture.set([], extra: [
    "screen_campaigns": [[
        "id": "paywall-locked", "type": "screen", "status": "active", "placements": ["locked_feature"],
        "screen": "paywall_a", "layer": "paywall-locked", "holdout": NSNull(), "review": ["review_by": "2026-12-26"],
    ], [
        "id": "offer-after-decline", "type": "screen", "status": "active", "placements": ["after_decline", "after_abandon"],
        "signal_where": ["prop": "placement", "in": ["locked_feature", "settings"]],
        "screen": "paywall_offer", "layer": "offer-after-decline", "holdout": NSNull(), "review": ["review_by": "2026-12-26"],
    ]],
    "screens": [
        "paywall_a": ["sha256": shaA, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip"],
        "paywall_offer": ["sha256": shaB, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip", "facts": ["paywall_declines"]],
    ],
])

private func close(_ placement: String, _ outcome: CampaignPaywallOutcome, campaign: String? = nil, screen: String? = nil) -> CampaignPaywallClose {
    CampaignPaywallClose(placement: placement, campaign: campaign, screen: screen, outcome: outcome, seconds: 4.26, planSelected: true,
                         via: .closeButton)
}

@MainActor
struct CampaignDeclineTests {
    private func runtime(_ harness: Harness, _ screens: FakeCampaignScreens) async -> CampaignRuntime {
        await harness.load(declineSet)
        return CampaignRuntime(engine: harness.engine, screens: screens)
    }

    @Test func aRemotePaywallClosedWithoutBuyingSendsTheSignalAndOpensAfterDecline() async throws {
        let harness = Harness(), screens = FakeCampaignScreens()
        screens.results = ["paywall_a": .closed, "paywall_offer": .purchased]
        screens.closes = ["paywall_a": close("locked_feature", .declined, campaign: "paywall-locked", screen: "paywall_a")]
        let runtime = await runtime(harness, screens)
        #expect(await runtime.register("locked_feature", source: "limit") == .purchased)
        #expect(screens.presented.map(\.screen.id) == ["paywall_a", "paywall_offer"])
        #expect(screens.presented.last?.placement == "after_decline")
        #expect(screens.presented.last?.source == "limit")
        let signal = try #require(harness.recorder.events(named: "paywall_declined").first)
        #expect(signal.parameters == [
            "placement": "locked_feature", "campaign": "paywall-locked", "screen": "paywall_a", "plan_selected": .bool(true),
            "seconds": .double(4.3), "via": "close_button",
        ])
        #expect(harness.engine.paywallDeclines == 1)
    }

    @Test func aPaywallRemovedByTheAppIsNotADeclineAndOpensNothing() async {
        let harness = Harness(), screens = FakeCampaignScreens()
        screens.results = ["paywall_a": .closed]
        screens.closes = ["paywall_a": close("locked_feature", .declined, campaign: "paywall-locked", screen: "paywall_a")]
        screens.isRemovedByTheApp = true
        let runtime = await runtime(harness, screens)
        #expect(await runtime.register("locked_feature") == .closed)
        #expect(screens.presented.map(\.screen.id) == ["paywall_a"])
        #expect(harness.count("paywall_declined") == 0)
        #expect(harness.count("campaign_dismissed") == 0)
        #expect(harness.engine.paywallDeclines == 0)
    }

    @Test func aCancelledPurchaseSheetSendsAbandonedAndOpensAfterAbandon() async {
        let harness = Harness(), screens = FakeCampaignScreens()
        screens.results = ["paywall_a": .closed, "paywall_offer": .closed]
        screens.closes = ["paywall_a": close("locked_feature", .abandoned(plan: "yearly"))]
        let runtime = await runtime(harness, screens)
        #expect(await runtime.register("locked_feature") == .closed)
        #expect(screens.presented.last?.placement == "after_abandon")
        #expect(harness.recorder.events(named: "paywall_purchase_abandoned").map { $0.parameters["product"] } == ["yearly"])
        #expect(harness.count("paywall_declined") == 0)
    }

    @Test func theAppsOwnPaywallReportsItsCloseAndTheSDKOpensTheFollowUp() async {
        let harness = Harness(), screens = FakeCampaignScreens()
        let runtime = await runtime(harness, screens)
        #expect(await runtime.paywallClosed(close("settings", .declined), source: "settings") == .purchased)
        #expect(screens.presented.map(\.screen.id) == ["paywall_offer"])
        #expect(harness.recorder.events(named: "paywall_declined").first?.parameters["placement"] == "settings")
        #expect(screens.presented.first?.facts == [CampaignRuntime.paywallDeclinesFact: .int(1)])
    }

    @Test func theSignalOnlyOpensCampaignsWhoseSignalWhereMatches() async {
        let harness = Harness(), screens = FakeCampaignScreens()
        let runtime = await runtime(harness, screens)
        #expect(await runtime.paywallClosed(close("onboarding_end", .declined)) == .skipped)
        #expect(harness.count("paywall_declined") == 1)
        #expect(screens.presented.isEmpty)
    }

    @Test func decliningTheFollowUpRecordsTheSignalButOpensNothingMore() async {
        let harness = Harness(), screens = FakeCampaignScreens()
        let runtime = await runtime(harness, screens)
        #expect(await runtime.paywallClosed(close("after_decline", .declined)) == .skipped)
        #expect(harness.count("paywall_declined") == 1)
        #expect(screens.presented.isEmpty)
    }

    @Test(arguments: [CampaignPaywallOutcome.purchased, .pending])
    func aPurchaseOrAPendingPurchaseIsNotADecline(outcome: CampaignPaywallOutcome) async {
        let harness = Harness(), screens = FakeCampaignScreens()
        let runtime = await runtime(harness, screens)
        #expect(await runtime.paywallClosed(close("settings", outcome)) == .skipped)
        #expect(harness.count("paywall_declined") == 0)
        #expect(harness.engine.paywallDeclines == 0)
    }

    @Test func theDeclineCountIsKeptAcrossLaunches() async {
        let storage = InMemoryCampaignStorage()
        let first = Harness(storage: storage)
        let runtime = await runtime(first, FakeCampaignScreens())
        _ = await runtime.paywallClosed(close("onboarding_end", .failed(plan: "monthly")))
        let second = Harness(storage: storage)
        await second.load(declineSet)
        #expect(second.engine.paywallDeclines == 1)
        #expect(first.recorder.events(named: "paywall_purchase_failed").map { $0.parameters["product"] } == ["monthly"])
    }
}

struct RemoteScreenPaywallCloseTests {
    private let plan = RemoteScreenPlan(screen: "paywall_a", sha256: shaA, kind: .paywall, placement: "settings", campaign: "paywall-settings")
    private let yearly = RemoteScreenProduct(packageID: "$rc_annual", productID: "y", price: "¥6,000", period: .year)
    private let start = Date(timeIntervalSince1970: 1_000)

    private func shown() -> RemoteScreenPaywallRecorder {
        var recorder = RemoteScreenPaywallRecorder(plan: plan)
        _ = recorder.shown(at: start) { 1 }
        return recorder
    }

    @Test func closingWithoutTryingToBuyIsADecline() {
        let close = shown().close(.swipe, at: start.addingTimeInterval(7))
        #expect(close == CampaignPaywallClose(placement: "settings", campaign: "paywall-settings", screen: "paywall_a", outcome: .declined,
                                              seconds: 7, via: .swipeDown))
    }

    @Test(arguments: [(RemoteScreenPurchaseResult.cancelled, CampaignPaywallOutcome.abandoned(plan: "yearly")),
                      (.failed, .failed(plan: "yearly")), (.pending, .pending)])
    func theLastPurchaseDecidesTheSignal(result: RemoteScreenPurchaseResult, outcome: CampaignPaywallOutcome) {
        var recorder = shown()
        _ = recorder.purchaseTapped(yearly, at: start)
        _ = recorder.purchaseResult(yearly, result, at: start)
        #expect(recorder.close(.closeButton, at: start)?.outcome == outcome)
    }

    @Test func aPlanChosenOnThePageIsCarried() {
        var recorder = shown()
        recorder.selectedPlan()
        #expect(recorder.close(.closeButton, at: start)?.planSelected == true)
    }

    @Test func aScreenThatIsNotAPaywallHasNoClose() {
        var recorder = RemoteScreenPaywallRecorder(plan: RemoteScreenPlan(screen: "card", sha256: shaA, kind: .card, placement: "home_card",
                                                                          campaign: "card"))
        _ = recorder.shown(at: start) { 1 }
        #expect(recorder.close(.closeButton, at: start) == nil)
    }
}
