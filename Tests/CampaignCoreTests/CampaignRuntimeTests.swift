@testable import CampaignCore
import CampaignTesting
import Foundation
import os
import Testing

private let sha = String(repeating: "c", count: 64)
private let shaA = String(repeating: "a", count: 64)

nonisolated(unsafe) private let runtimeSet = Fixture.set([], extra: [
    "screen_campaigns": [[
        "id": "paywall_locked_feature", "type": "screen", "status": "active", "placements": ["locked_feature"],
        "screen": "paywall_a", "layer": "paywall_locked_feature", "holdout": NSNull(), "review": ["review_by": "2026-12-26"],
    ], [
        "id": "card_home", "type": "screen", "status": "active", "placements": ["home_card"],
        "screen": "card_a", "layer": "card_home", "holdout": NSNull(), "review": ["review_by": "2026-12-26"],
    ]],
    "screens": [
        "paywall_a": ["sha256": shaA, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip", "facts": ["habit_count"]],
        "card_a": ["sha256": sha, "script_sha256": scriptHash, "kind": "card", "fallback": "skip", "facts": ["habit_count"],
                   "surface": ["task": "week_review", "send": ["habit_count"]]],
    ],
    "pricing": ["tiers": [["id": "t4800", "offering": "tier_4800"], ["id": "t6000", "offering": "no_trial", "default": true]]],
])

@MainActor
final class FakeCampaignScreens: CampaignScreenPresenting {
    let clock: any RemoteScreenClock = SystemRemoteScreenClock()
    var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var visibleResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var onShown: (@MainActor (RemoteScreenRequest) -> Void)?
    var onInlineClosed: (@MainActor (RemoteScreenRequest, RemoteScreenCloseHow) -> Void)?
    var onPersonChange: (@MainActor () -> Void)?
    private(set) var personTurn = 0
    var inlineAgain: (@MainActor (RemoteScreenRequest, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var leftWithThePerson = false
    var isRemovedByTheApp = false

    func changePerson() {
        personTurn += 1
        onPersonChange?()
    }

    var result = RemoteScreenResult.purchased
    var lastCloseHow: RemoteScreenCloseHow?
    var closes: [String: CampaignPaywallClose] = [:]
    var results: [String: RemoteScreenResult] = [:]
    private(set) var lastPaywallClose: CampaignPaywallClose?
    private(set) var held: [RemoteScreenRequest] = []
    private(set) var presented: [RemoteScreenRequest] = []
    private(set) var kept: Set<String>?
    private(set) var prefetched: [String] = []
    private(set) var steps: [String] = []

    var holdMs = 0

    private(set) var prepared: [RemoteScreenRequest] = []

    func prepareSurface(_ request: RemoteScreenRequest) async -> Bool {
        prepared.append(request)
        return true
    }

    func hold(_ request: RemoteScreenRequest) async {
        held.append(request)
        steps.append("hold:\(request.screen.id)")
        if holdMs > 0 { await clock.sleep(ms: holdMs) }
    }

    func present(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                 presented report: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> RemoteScreenResult {
        presented.append(request)
        steps.append("present:\(request.screen.id)")
        let at = clock.nowMs()
        onShown?(request)
        report(RemoteScreenPresented(screen: request.screen.id, render: .prepared, miss: .none, readyAtMs: at, presentAtMs: at,
                                     presentedAtMs: at))
        lastPaywallClose = closes[request.screen.id]
        if isRemovedByTheApp { request.removal?.mark() }
        return results[request.screen.id] ?? result
    }

    func dropStale(keeping sha256s: Set<String>) { kept = sha256s }

    func prefetch(_ screens: [RemoteScreenSpec]) async { prefetched = screens.map(\.id).sorted() }
}

@MainActor
final class PricingCalls {
    var tier: String? = "t4800"
    var refreshed: [String?] = []
    var exposed: [String] = []

    var pricing: CampaignPricing {
        CampaignPricing(personTier: { self.tier }, assignmentSource: { "app_transaction" }, storefront: { "JPN" },
                        refresh: { self.refreshed.append($0) }, exposed: { self.exposed.append($0) })
    }
}

private struct FactReads: Sendable {
    let stream: AsyncStream<Int>

    init(_ stream: AsyncStream<Int>) { self.stream = stream }

    func next() async -> RemoteScreenFact? {
        for await value in stream { return .int(value) }
        return nil
    }
}

@MainActor
struct CampaignRuntimeTests {
    private func runtime(_ harness: Harness, _ screens: FakeCampaignScreens, _ calls: PricingCalls) async -> CampaignRuntime {
        await harness.load(runtimeSet)
        return CampaignRuntime(engine: harness.engine, screens: screens, pricing: calls.pricing)
    }

    @Test func aTapShowsTheScreenWithTheProvidedFactsAndThePersonsOffering() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        runtime.facts.provide("habit_count") { .int(3) }
        let result = await runtime.register("locked_feature", source: "limit", tappedAt: .now - .milliseconds(40))
        #expect(result == .purchased)
        let shown = try #require(screens.presented.first)
        #expect(shown.screen.id == "paywall_a")
        #expect(shown.source == "limit")
        #expect(shown.facts == ["habit_count": .int(3)])
        #expect(shown.offering == "tier_4800" && shown.priceTier == "t4800")
        #expect(calls.exposed == ["t4800"])
        let presented = try #require(harness.recorder.events(named: "campaign_presented").first)
        #expect(presented.parameters["render"] == "prepared")
        guard case .int(let registerMs) = presented.parameters["register_ms"] else { Issue.record("no register_ms"); return }
        #expect(registerMs >= 40)
        #expect(harness.count("campaign_action_completed") == 1)
        await waitUntil { harness.count("campaign_shown") == 1 }
    }

    @Test func aSurfaceIsPreparedForAPlacementWithoutRecordingAnything() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        runtime.facts.provide("habit_count") { .int(3) }
        #expect(await runtime.prepareSurface("home_card", source: "home"))
        let prepared = try #require(screens.prepared.first)
        #expect(prepared.screen.surface == ScreenSurfaceSpec(task: "week_review", send: ["habit_count"]))
        #expect(prepared.facts["habit_count"] == .int(3))
        #expect(await !runtime.prepareSurface("settings"))
        #expect(screens.prepared.count == 1)
        #expect(screens.steps.isEmpty)
        #expect(harness.count("campaign_shown") == 0)
    }

    @Test func aScreenThatLeftWithThePersonIsNotRecordedAsDismissed() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        screens.result = .closed
        screens.leftWithThePerson = true
        #expect(await runtime.register("locked_feature", tappedAt: .now) == .closed)
        #expect(harness.count("campaign_dismissed") == 0)
        screens.leftWithThePerson = false
        #expect(await runtime.register("locked_feature", tappedAt: .now) == .closed)
        #expect(harness.count("campaign_dismissed") == 1)
    }

    @Test func aCardMadeAgainIsTheSameCampaignWithTheFactsOfNow() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        runtime.facts.provide("habit_count") { .int(screens.personTurn) }
        let first = try #require(await screens.inlineResolver?("home_card", [:]))
        screens.changePerson()
        let again = try #require(await screens.inlineAgain?(first, ["habit_name": .string("Run")]))
        #expect(again.campaign == first.campaign)
        #expect(again.personTurn == 1)
        #expect(again.facts == ["habit_count": .int(1), "habit_name": .string("Run")])
    }

    @Test func givenFactsAreLaidOverTheFactsOfTheApp() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        runtime.facts.provide("habit_count") { .int(3) }
        runtime.facts.provide("habit_name") { .string("Run") }
        let inline = try #require(await screens.inlineResolver?("home_card", ["habit_count": .int(5)]))
        #expect(inline.facts == ["habit_count": .int(5), "habit_name": .string("Run")])
        let visible = try #require(await screens.visibleResolver?("locked_feature", nil, ["habit_name": .string("Swim")]))
        #expect(visible.facts == ["habit_count": .int(3), "habit_name": .string("Swim")])
        #expect(await runtime.prepareSurface("home_card", facts: ["habit_name": .string("Read")]))
        #expect(screens.prepared.first?.facts == ["habit_count": .int(3), "habit_name": .string("Read")])
    }

    @Test(arguments: ["home_card", "locked_feature"])
    func factsAreReadAgainBeforeTheNextPersonIsAskedFor(_ placement: String) async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        let answers = AsyncStream.makeStream(of: Int.self)
        let reads = FactReads(answers.stream)
        runtime.facts.provide("habit_count", cached: { await reads.next() })
        answers.continuation.yield(3)
        await runtime.facts.reload()
        screens.changePerson()
        let resolving = Task { placement == "home_card" ? await screens.inlineResolver?(placement, [:]) : await screens.visibleResolver?(placement, nil, [:]) }
        for _ in 0..<50 { await Task.yield() }
        answers.continuation.yield(8)
        let request = try #require(await resolving.value)
        #expect(request.facts["habit_count"] == .int(8))
        #expect(request.personTurn == 1)
    }

    @Test func aPaywallWithoutASurfaceIsDecidedWithTheFactsOfTheNextPerson() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        await harness.load(Fixture.set([], extra: [
            "screen_campaigns": [[
                "id": "busy", "type": "screen", "status": "active", "placements": ["locked_feature"], "screen": "paywall_a", "layer": "busy",
                "holdout": NSNull(), "audience": ["all": [["fact": "habit_count", "gte": 7]]], "review": ["review_by": "2026-12-26"],
            ]],
            "screens": ["paywall_a": ["sha256": shaA, "script_sha256": scriptHash, "kind": "paywall", "fallback": "skip", "facts": ["habit_count"]]],
        ]))
        let runtime = CampaignRuntime(engine: harness.engine, screens: screens, pricing: calls.pricing)
        let answers = AsyncStream.makeStream(of: Int.self)
        let reads = FactReads(answers.stream)
        runtime.facts.provide("habit_count", cached: { await reads.next() })
        answers.continuation.yield(3)
        await runtime.facts.reload()
        #expect(await runtime.register("locked_feature", tappedAt: .now) == .skipped)
        screens.changePerson()
        let tapped = Task { await runtime.register("locked_feature", tappedAt: .now) }
        for _ in 0..<50 { await Task.yield() }
        answers.continuation.yield(8)
        #expect(await tapped.value == .purchased)
        #expect(screens.presented.map(\.facts) == [["habit_count": .int(8)]])
    }

    @Test func aFactThatCannotBeReadAgainIsNotTheOneOfThePersonBefore() async {
        let facts = CampaignFacts()
        let clock = SteppedRemoteScreenClock()
        let answers = AsyncStream.makeStream(of: Int.self)
        let reads = FactReads(answers.stream)
        facts.provide("count", cached: { await reads.next() })
        answers.continuation.yield(3)
        await facts.reload()
        #expect(facts.values == ["count": .int(3)])
        facts.forgetThePersonBefore()
        #expect(facts.values.isEmpty)
        let task = Task { await facts.reloadForTheNextPerson(clock: clock) }
        let steps = Task { @MainActor in
            while !Task.isCancelled {
                clock.advance(ms: 1000)
                await Task.yield()
            }
        }
        await task.value
        steps.cancel()
        #expect(facts.values.isEmpty)
        answers.continuation.yield(8)
        await waitUntil { facts.values == ["count": .int(8)] }
        #expect(facts.values == ["count": .int(8)])
    }

    @Test func aReadStartedForThePersonBeforeIsThrownAwayWhenItArrivesLate() async {
        let facts = CampaignFacts()
        let clock = SteppedRemoteScreenClock()
        let before = AsyncStream.makeStream(of: Int.self), after = AsyncStream.makeStream(of: Int.self)
        let reads = [FactReads(before.stream), FactReads(after.stream)]
        let asked = OSAllocatedUnfairLock(initialState: 0)
        facts.provide("count", cached: {
            let index = asked.withLock { asked in
                defer { asked += 1 }
                return asked
            }
            return await reads[index].next()
        })
        let late = Task { await facts.reload() }
        await waitUntil { asked.withLock { $0 } == 1 }
        let steps = Task { @MainActor in
            while !Task.isCancelled {
                clock.advance(ms: 1000)
                await Task.yield()
            }
        }
        facts.forgetThePersonBefore()
        await facts.reloadForTheNextPerson(clock: clock)
        steps.cancel()
        before.continuation.yield(3)
        await late.value
        #expect(facts.values.isEmpty)
        after.continuation.yield(8)
        await waitUntil { !facts.values.isEmpty }
        #expect(facts.values == ["count": .int(8)])
    }

    @Test func aReadThatStartedEarlierDoesNotReplaceALaterOne() async {
        let facts = CampaignFacts()
        let early = AsyncStream.makeStream(of: Int.self), late = AsyncStream.makeStream(of: Int.self)
        let reads = [FactReads(early.stream), FactReads(late.stream)]
        let asked = OSAllocatedUnfairLock(initialState: 0)
        facts.provide("count", cached: {
            let index = asked.withLock { asked in
                defer { asked += 1 }
                return asked
            }
            return await reads[index].next()
        })
        let first = Task { await facts.reload() }
        await waitUntil { asked.withLock { $0 } == 1 }
        let second = Task { await facts.reload() }
        await waitUntil { asked.withLock { $0 } == 2 }
        late.continuation.yield(2)
        await second.value
        early.continuation.yield(1)
        await first.value
        #expect(facts.values == ["count": .int(2)])
    }

    @Test func aPlacementRegisteredWithoutATapIsHeldBeforeItIsPresented() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        _ = await runtime.register("locked_feature")
        #expect(screens.steps == ["hold:paywall_a", "present:paywall_a"])
    }

    @Test func aScreenThatTakesTooLongToHoldStillGetsAResult() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        screens.holdMs = 60_000
        screens.result = .skipped
        let runtime = await runtime(harness, screens, calls)
        let started = ContinuousClock.now
        #expect(await runtime.register("locked_feature") == .skipped)
        #expect(ContinuousClock.now - started < .seconds(30))
        #expect(screens.steps == ["hold:paywall_a", "present:paywall_a"])
    }

    @Test func aTappedPlacementIsPresentedWithoutWaitingToHoldIt() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        _ = await runtime.register("locked_feature", tappedAt: .now)
        #expect(screens.steps == ["present:paywall_a"])
    }

    @Test func aPlacementWithNoScreenIsSkippedWithoutShowingAnything() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        #expect(await runtime.register("settings") == .skipped)
        #expect(await runtime.register("home_card") == .skipped)
        #expect(screens.presented.isEmpty)
    }

    @Test(arguments: [(RemoteScreenCloseHow.swipe, "swipe_down"), (.closeButton, "close_button"), (.action, "secondary")])
    func aClosedScreenIsRecordedAsDismissedTheWayItWasClosed(how: RemoteScreenCloseHow, via: String) async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        screens.result = .closed
        screens.lastCloseHow = how
        let runtime = await runtime(harness, screens, calls)
        #expect(await runtime.register("locked_feature") == .closed)
        #expect(harness.recorder.events(named: "campaign_dismissed").map { $0.parameters["via"] } == [.string(via)])
    }

    @Test func aVisibleButtonHoldsItsScreenAndChangedFactsReachIt() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        var count = 1
        runtime.facts.provide("habit_count") { .int(count) }
        await runtime.visible("locked_feature", source: "limit")
        #expect(screens.held.map(\.screen.id) == ["paywall_a"])
        #expect(harness.count("campaign_eligible") == 0)
        count = 2
        await runtime.facts.invalidate(["habit_count"])
        #expect(screens.held.last?.facts == ["habit_count": .int(2)])
        runtime.hidden("locked_feature")
        await runtime.facts.invalidate(["habit_count"])
        #expect(screens.held.count == 2)
        await runtime.visible("home_card")
        #expect(screens.held.count == 2)
    }

    @Test func cachedFactsAreReadAheadAndOnlyAgainWhenInvalidated() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        let reads = Box(0)
        runtime.facts.provide("habit_count", cached: {
            reads.value += 1
            return .int(reads.value)
        })
        #expect(runtime.facts.values.isEmpty)
        await runtime.refresh()
        #expect(runtime.facts.values == ["habit_count": .int(1)])
        _ = await runtime.register("locked_feature")
        #expect(reads.value == 1)
        await runtime.facts.invalidate(["habit_count", "unknown"])
        #expect(runtime.facts.values == ["habit_count": .int(2)])
    }

    @Test func refreshingReadsThePricingThenKeepsOnlyTheSetsScreens() async {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        await runtime.refresh()
        #expect(calls.refreshed == ["JPN"])
        #expect(screens.kept == [shaA, sha])
        #expect(screens.prefetched == ["card_a", "paywall_a"])
        #expect(await runtime.priceTier()?.offering == "tier_4800")
        calls.tier = nil
        #expect(await runtime.priceTier()?.offering == "no_trial")
    }

    @Test func anInlineScreenIsResolvedThroughTheScreens() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        let inline = try #require(await screens.inlineResolver?("home_card", [:]))
        #expect(inline.screen.id == "card_a")
        #expect(await screens.inlineResolver?("locked_feature", [:]) == nil)
        #expect(await screens.visibleResolver?("home_card", nil, [:]) == nil)
        #expect(await screens.visibleResolver?("locked_feature", nil, [:])?.screen.id == "paywall_a")
        _ = runtime
    }

    @Test func closingAnInlineScreenIsKeptAsADismissal() async throws {
        let harness = Harness(), screens = FakeCampaignScreens(), calls = PricingCalls()
        let runtime = await runtime(harness, screens, calls)
        let inline = try #require(await screens.inlineResolver?("home_card", [:]))
        let campaign = try #require(inline.campaign)
        #expect(runtime.engine.history.campaigns[campaign]?.dismissedAt == nil)
        screens.onInlineClosed?(inline, .closeButton)
        while runtime.engine.history.campaigns[campaign]?.dismissedAt == nil, !Task.isCancelled { await Task.yield() }
        #expect(runtime.engine.history.campaigns[campaign]?.dismissedAt != nil)
    }

    @Test func mapsTheScreenAndThePriceTier() throws {
        let script = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        let screen = CampaignScreen(id: "paywall_a", sha256: sha, kind: "paywall", minHost: "0.1.0", fallback: "skip", facts: ["n"],
                                    bytes: 1000, scriptSHA256: script)
        let spec = try #require(CampaignScreenMapping.spec(screen))
        #expect(spec.kind == .paywall && spec.fallback == .skip && spec.minHost == ["ios": "0.1.0"] && spec.swipeToClose)
        #expect(spec.scriptSHA256 == script && spec.bytes == 1000)
        #expect(spec.presentation == .full)
        let sheet = CampaignScreen(id: "paywall_b", sha256: sha, kind: "paywall", presentation: "sheet")
        #expect(CampaignScreenMapping.spec(sheet)?.presentation == .sheet)
        #expect(CampaignScreenMapping.spec(CampaignScreen(id: "x", sha256: sha, kind: "popover")) == nil)

        let ladder = CampaignScreenMapping.ladder([CampaignPriceTier(id: "t4800", offering: "tier_4800"),
                                                       CampaignPriceTier(id: "t6000", offering: "no_trial", isDefault: true)])
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "app_transaction", storefront: "JPN")?.offering
            == "tier_4800")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "install_id", storefront: "JPN")?.offering
            == "no_trial")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "app_transaction", storefront: "DEU")?.offering
            == "no_trial")
        #expect(CampaignScreenMapping.campaignValue(.date(Date(timeIntervalSince1970: 2))) == .int(2000))
    }

    @Test func aPresentationCountsEveryStepFromTheTap() {
        let fallback = CampaignScreenMapping.presented(
            RemoteScreenPresented(screen: "a", render: .fallback, miss: .keyMismatch, fallbackReason: .notReady, presentAtMs: 1350),
            sinceTapMs: 300, factsMs: 250, tappedAtMs: 1000, decidedAtMs: 1320)
        #expect(fallback == CampaignScreenPresented(screen: "a", render: .fallback, miss: .keyMismatch, fallbackReason: .notReady, factsMs: 250,
                                                    registerMs: 300, decideMs: 320, presentMs: 350))
        let shown = CampaignScreenMapping.presented(
            RemoteScreenPresented(screen: "b", render: .opened, miss: .notPrepared, readyAtMs: 1400, presentAtMs: 1410, presentedAtMs: 1900),
            sinceTapMs: 300, factsMs: 250, tappedAtMs: 1000, decidedAtMs: 1320)
        #expect(shown == CampaignScreenPresented(screen: "b", render: .opened, miss: .notPrepared, factsMs: 250, registerMs: 300,
                                                 decideMs: 320, readyMs: 400, presentMs: 410, presentedMs: 900))
        for render in RemoteScreenRender.allCases { #expect(CampaignScreenPresented.Render(rawValue: render.rawValue) != nil) }
        for miss in RemoteScreenHeldMiss.allCases { #expect(CampaignScreenPresented.Miss(rawValue: miss.rawValue) != nil) }
        for reason in RemoteScreenFallbackReason.allCases {
            #expect(CampaignScreenPresented.FallbackReason(rawValue: reason.rawValue) != nil)
        }
        #expect(RemoteScreenPresented(screen: "a", render: .opened, miss: .none, fallbackReason: .failed).fallbackReason == nil)
    }

    @Test func theScreenKeepsItsCloseSide() throws {
        #expect(CampaignScreenMapping.spec(CampaignScreen(id: "a", sha256: sha, kind: "paywall", close: "start"))?.close == .start)
        #expect(CampaignScreenMapping.spec(CampaignScreen(id: "a", sha256: sha, kind: "paywall", close: "end"))?.close == .end)
        #expect(CampaignScreenMapping.spec(CampaignScreen(id: "a", sha256: sha, kind: "paywall"))?.close == nil)
    }

    @Test func aCampaignWithItsOwnOfferingSellsThatOfferingInsteadOfThePersonsTier() throws {
        let json = """
        {"schema_version":1,"project":"p","version":3,"campaigns":[],"targets":{},
         "screens":{"paywall_a":{"sha256":"\(sha)","script_sha256":"\(scriptHash)","kind":"paywall","bytes":1000,"close":"end"}},
         "pricing":{"version":1,"tiers":[{"id":"t4800","offering":"tier_4800"},{"id":"t6000","offering":"no_trial","default":true}]}}
        """
        guard case .loaded(let set, _) = CampaignSetLoader.load(Data(json.utf8), registry: CampaignRegistry(placements: [], actions: [:], facts: [:], assets: []))
        else { Issue.record("set not loaded"); return }
        let screen = try #require(set.screens["paywall_a"])
        func request(_ paywall: CampaignPaywall?) -> RemoteScreenRequest? {
            CampaignScreenMapping.request(CampaignScreenChoice(campaign: "c1", screen: screen, setVersion: 3, placement: "after_close", paywall: paywall),
                                           set: set, facts: [:], personTier: "t4800", assignmentSource: "app_transaction", storefront: "JPN")
        }
        let pinned = try #require(request(CampaignPaywall(offering: "offer_after_close")))
        #expect(pinned.offering == "offer_after_close")
        #expect(pinned.priceTier == nil)
        #expect(pinned.screen.close == .end)
        let tiered = try #require(request(nil))
        #expect(tiered.offering == "tier_4800")
        #expect(tiered.priceTier == "t4800")
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { await Task.yield() }
}
