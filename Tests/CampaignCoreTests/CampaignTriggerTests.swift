@testable import CampaignCore
import CampaignTesting
import Foundation
import RulesCore
import Testing

private let modalSHA = String(repeating: "b", count: 64)

nonisolated(unsafe) private let triggerScreens: [String: Any] = [
    "streak_modal_v1": ["sha256": modalSHA, "script_sha256": scriptHash, "kind": "modal"],
    "offer_modal_v1": ["sha256": modalSHA, "script_sha256": scriptHash, "kind": "modal"],
    "welcome_back_banner_v1": ["sha256": modalSHA, "script_sha256": scriptHash, "kind": "banner", "presentation": "overlay", "dismiss": ["after_seconds": 4]],
]

private func eventScreen(_ trigger: [String: Any], id: String = "streak-after-achieved") -> [String: Any] {
    [
        "schema_version": 1, "id": id, "type": "screen", "status": "active", "priority": 60, "platforms": ["ios", "android"],
        "starts_at": NSNull(), "ends_at": NSNull(), "placements": ["on_event"], "triggers": [trigger], "audience": NSNull(),
        "limits": ["max_shown": 20, "min_hours_between": 0, "after_dismiss_days": 0, "after_action_days": NSNull()],
        "layer": id, "holdout": NSNull(), "screen": "streak_modal_v1",
        "app_version": ["ios": ["min": "0.0", "exclude": []], "android": ["min": "0.0", "exclude": []]],
    ]
}

private func placedScreen(_ id: String, placement: String) -> [String: Any] {
    [
        "id": id, "type": "screen", "status": "active", "placements": [placement], "audience": NSNull(),
        "screen": "offer_modal_v1", "layer": id, "holdout": NSNull(),
    ]
}

private func triggerSet(_ campaigns: [[String: Any]], policy: [String: Any] = [:]) -> Data {
    Fixture.set([], policy: policy, extra: ["screen_campaigns": campaigns, "screens": triggerScreens])
}

private let achieved = CampaignObservedEvent(name: "habit_achieved", props: ["habit": "walk"])

final class HookClock: CampaignClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var hook: (@Sendable () async -> Void)?

    init(_ now: Date) { current = now }

    var now: Date { lock.withLock { current } }

    func onNextSleep(_ hook: @escaping @Sendable () async -> Void) { lock.withLock { self.hook = hook } }

    func sleep(seconds: Double) async throws {
        let hook = lock.withLock {
            current = current.addingTimeInterval(seconds)
            let next = self.hook
            self.hook = nil
            return next
        }
        await hook?()
    }
}

@MainActor
private final class DelayRig {
    let clock = HookClock(Fixture.start)
    let recorder = CampaignEventRecorder()
    let shown = Box<[CampaignScreenChoice]>([])
    let engine: CampaignEngine

    init(_ data: Data) async {
        let fetcher = FakeCampaignSetFetcher()
        await fetcher.enqueue(.set(data, etag: "\"v1\""))
        engine = CampaignEngine(
            fetcher: fetcher, storage: InMemoryCampaignStorage(),
            context: CampaignContext(appVersion: "3.3.0", build: "330", channel: "appstore", lang: "ja", region: "JP",
                                     timeZone: TimeZone(identifier: "Asia/Tokyo")!),
            person: { "user-6" }, placements: [], record: recorder.record, clock: clock, images: FakeImagePrefetcher())
        let shown = shown
        engine.presentScreen = { choice in shown.value.append(choice) }
        await engine.refresh()
    }
}

@MainActor
struct CampaignTriggerTests {
    @Test func aProductLimitIsReportedOncePerCampaignThatWasNeverShown() async throws {
        let harness = Harness()
        let shown = Box<[CampaignScreenChoice]>([])
        harness.engine.presentScreen = { choice in shown.value.append(choice) }
        let trigger: [String: Any] = ["id": "done", "event": "habit_achieved", "where": NSNull(), "wait_seconds": 0]
        let first = eventScreen(trigger, id: "first").merging(["priority": 90]) { $1 }
        var missed = eventScreen(trigger, id: "missed")
        missed["audience"] = ["fact": "platform", "eq": "android"]
        await harness.load(triggerSet([first, eventScreen(["id": "left", "event": "habit_left", "where": NSNull(), "wait_seconds": 0], id: "second"), missed]))
        await harness.engine.receive(achieved)
        await harness.engine.screenShown(try #require(shown.value.first))

        await harness.engine.receive(achieved)
        await harness.engine.receive(CampaignObservedEvent(name: "habit_left", props: [:]))
        await harness.engine.receive(CampaignObservedEvent(name: "habit_left", props: [:]))

        #expect(shown.value.map(\.campaign) == ["first"])
        #expect(harness.recorder.events(named: "campaign_skipped").map { [$0.stringParameters["campaign"], $0.stringParameters["trigger"], $0.stringParameters["reason"]] }
            == [["second", "left", "limited_max_per_session"]])
    }

    @Test func aScreenAfterADeclineReportsTheProductLimitToo() async throws {
        let harness = Harness()
        let shown = Box<[CampaignScreenChoice]>([])
        harness.engine.presentScreen = { choice in shown.value.append(choice) }
        await harness.load(triggerSet([
            eventScreen(["id": "done", "event": "habit_achieved", "where": NSNull(), "wait_seconds": 0]),
            placedScreen("trial-after-decline", placement: "after_decline"),
        ]))
        await harness.engine.receive(achieved)
        await harness.engine.screenShown(try #require(shown.value.first))

        for _ in 0 ..< 2 { #expect(await harness.engine.decideScreen(placement: "after_decline") == .none) }

        #expect(harness.recorder.events(named: "campaign_skipped").map { [$0.stringParameters["campaign"], $0.stringParameters["trigger"], $0.stringParameters["reason"]] }
            == [["trial-after-decline", "after_decline", "limited_max_per_session"]])
    }

    @Test func aTriggerCountIsNotReadyOnceThenCountsTheEventsAfterIt() async throws {
        let harness = Harness()
        let shown = Box<[CampaignScreenChoice]>([])
        harness.engine.presentScreen = { choice in shown.value.append(choice) }
        await harness.load(triggerSet([eventScreen(["id": "second", "event": "habit_achieved", "where": NSNull(), "wait_seconds": 0,
                                                    "count": ["eq": 3]])]))
        harness.clock.advance(by: 60)
        await harness.engine.receive(achieved)
        harness.clock.advance(by: 60)
        await harness.engine.receive(achieved)
        #expect(shown.value.isEmpty)
        #expect(harness.recorder.events(named: "campaign_skipped").map { $0.stringParameters["reason"] } == ["count_not_ready"])

        let counts = try #require(harness.engine.history.counts)
        let entry = try #require(counts.entry(RuleCountKey(event: "habit_achieved", whereJSON: .null)))
        #expect(entry.startedAt == counts.firstSeenAt)
        #expect(entry.total == 2)
        #expect(counts.notReadyReported == ["streak-after-achieved"])

        harness.clock.advance(by: 60)
        await harness.engine.receive(achieved)
        let choice = try #require(shown.value.first)
        #expect(choice.campaign == "streak-after-achieved")
        #expect(choice.placement == "on_event")
        #expect(choice.trigger == "second")
        #expect(choice.screen.id == "streak_modal_v1")
        #expect(harness.engine.history.counts?.entry(RuleCountKey(event: "habit_achieved", whereJSON: .null))?.total == 3)
    }

    @Test func theCountStoreKeepsOnlyWhatTheSetCountsAndForgetsOldDays() async throws {
        let harness = Harness()
        await harness.load(triggerSet([eventScreen(["id": "walk", "event": "habit_achieved", "where": ["prop": "habit", "eq": "walk"],
                                                    "wait_seconds": 0, "count": ["gte": 1, "within_days": 7]])]))
        let set = try #require(harness.engine.set)
        let start = Fixture.start
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let key = RuleCountKey(event: "habit_achieved", whereJSON: .object(["prop": .string("habit"), "eq": .string("walk")]))
        let update = { (store: CampaignCounts?, event: CampaignObservedEvent, at: Date) in
            CampaignCounts.updated(store, set: set, registry: harness.engine.registry, event: event, now: at, firstSeenAt: start,
                                   timeZone: tokyo, reported: [])
        }

        let late = try #require(update(nil, CampaignObservedEvent(name: "habit_achieved", props: ["habit": "read"]), start.addingTimeInterval(20 * 60)))
        #expect(late.entry(key)?.startedAt == start.addingTimeInterval(20 * 60))
        #expect(late.entry(key)?.total == 0)

        var store = try #require(update(nil, achieved, start.addingTimeInterval(5 * 60)))
        #expect(store.entry(key)?.startedAt == start)
        #expect(store.entry(key)?.total == 1)
        store = try #require(update(store, CampaignObservedEvent(name: "campaign_shown"), start.addingTimeInterval(6 * 60)))
        #expect(store.entry(key)?.total == 1)

        store = try #require(update(store, achieved, start.addingTimeInterval(91 * 86400)))
        #expect(store.entry(key)?.days.count == 1)
        #expect(store.entry(key)?.total == 2)

        let other = try #require(CampaignCounts.updated(store, set: CampaignSetLoader.loadedSet(triggerSet([])),
                                                        registry: harness.engine.registry, event: achieved,
                                                        now: start.addingTimeInterval(120 * 86400), firstSeenAt: start, timeZone: tokyo,
                                                        reported: ["gone"]))
        #expect(other.entry(key) != nil)
        #expect(other.notReadyReported == ["gone"])
        let dropped = try #require(CampaignCounts.updated(other, set: CampaignSetLoader.loadedSet(triggerSet([])),
                                                          registry: harness.engine.registry, event: achieved,
                                                          now: start.addingTimeInterval(122 * 86400), firstSeenAt: start, timeZone: tokyo,
                                                          reported: []))
        #expect(dropped.entry(key) == nil)
    }

    @Test func aVisitStartsAtLaunchAndAfterHalfAnHourAway() async throws {
        let storage = InMemoryCampaignStorage()
        let clock = FakeCampaignClock(Fixture.start)
        let harness = Harness(storage: storage, clock: clock)
        await harness.load()
        let first = try #require(harness.recorder.events(named: "session_started").first)
        #expect(first.parameters == ["cold": true, "session_number": 1])

        await harness.engine.enteredBackground()
        clock.advance(by: 10 * 60)
        await harness.engine.enteredForeground()
        #expect(harness.count("session_started") == 1)

        await harness.engine.enteredBackground()
        clock.advance(by: 31 * 60)
        await harness.engine.enteredForeground()
        #expect(harness.recorder.events(named: "session_started").last?.parameters
            == ["cold": false, "session_number": 2, "minutes_since_last": 31])

        await harness.engine.enteredBackground()
        clock.advance(by: 2 * 3600)
        let relaunched = Harness(storage: storage, clock: clock)
        await relaunched.load()
        #expect(relaunched.recorder.events(named: "session_started").first?.parameters
            == ["cold": true, "session_number": 3, "minutes_since_last": 120])
        #expect(relaunched.engine.sessionNumber == 3)
    }

    @Test func aNewVisitLetsTheSessionLimitShowAgain() async throws {
        let harness = Harness(placements: [CampaignTemplate.ReviewAsk.self])
        await harness.load(Fixture.set([Fixture.reviewAsk(["limits": ["max_shown": 3, "min_hours_between": 0, "after_dismiss_days": 0,
                                                                      "after_action_days": 0]])],
                                       policy: ["max_per_day": 5]))
        let third = CampaignObservedEvent(name: "exchange_completed", props: ["count": 3])
        await harness.engine.receive(third)
        #expect(harness.reviews.value == 1)
        harness.clock.advance(by: 20 * 60)
        await harness.engine.receive(third)
        #expect(harness.reviews.value == 1)
        await harness.engine.enteredBackground()
        harness.clock.advance(by: 31 * 60)
        await harness.engine.enteredForeground()
        await harness.engine.receive(third)
        #expect(harness.reviews.value == 2)
        #expect(harness.engine.history.lastPopupAt == Fixture.start.addingTimeInterval(51 * 60))
    }

    @Test func aDelayedScreenShowsWhenNothingMoved() async throws {
        let rig = await DelayRig(triggerSet([eventScreen(["id": "achieved", "event": "habit_achieved", "where": NSNull(), "wait_seconds": 10,
                                                          "delay_seconds": 2])]))
        let before = rig.clock.now
        await rig.engine.receive(achieved)
        #expect(rig.shown.value.map(\.trigger) == ["achieved"])
        #expect(rig.clock.now == before.addingTimeInterval(2))
        #expect(rig.recorder.events(named: "campaign_skipped").isEmpty)
    }

    @Test func aDelayedScreenIsDroppedWhenTheScreenChanges() async throws {
        let rig = await DelayRig(triggerSet([eventScreen(["id": "achieved", "event": "habit_achieved", "where": NSNull(), "wait_seconds": 10,
                                                          "delay_seconds": 2])]))
        await rig.engine.receive(CampaignObservedEvent(name: "screen_viewed", props: ["screen": "home"]))
        let engine = rig.engine
        rig.clock.onNextSleep { await engine.receive(CampaignObservedEvent(name: "screen_viewed", props: ["screen": "settings"])) }
        await rig.engine.receive(achieved)
        #expect(rig.shown.value.isEmpty)
        #expect(rig.recorder.events(named: "campaign_skipped").map { $0.stringParameters["reason"] } == ["moved_on"])
    }

    @Test func aDelayedScreenIsDroppedWhenTheAppGoesAway() async throws {
        let rig = await DelayRig(triggerSet([eventScreen(["id": "achieved", "event": "habit_achieved", "where": NSNull(), "wait_seconds": 10,
                                                          "delay_seconds": 2])]))
        let engine = rig.engine
        rig.clock.onNextSleep { await engine.enteredBackground() }
        await rig.engine.receive(achieved)
        #expect(rig.shown.value.isEmpty)
        #expect(rig.recorder.events(named: "campaign_skipped").map { $0.stringParameters["reason"] } == ["moved_on"])
    }

    @Test func screensTheSDKOpensFollowTheProductLimits() async throws {
        let harness = Harness()
        await harness.load(triggerSet([placedScreen("after-decline-offer", placement: "after_decline"),
                                       placedScreen("locked-feature-paywall", placement: "locked_feature")]))
        guard case .show(let offer) = await harness.engine.decideScreen(placement: "after_decline") else {
            Issue.record("after_decline に出なかった")
            return
        }
        await harness.engine.screenShown(offer)
        #expect(harness.engine.history.lastPopupAt == Fixture.start)
        harness.clock.advance(by: 60)
        #expect(await harness.engine.decideScreen(placement: "after_decline") == .none)
        guard case .show = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("本人が開く出す場所が止まった")
            return
        }
    }

    @Test func theDeclinedPaywallDoesNotHoldBackTheOfferAfterIt() async throws {
        let harness = Harness()
        await harness.load(triggerSet([placedScreen("after-decline-offer", placement: "after_decline"),
                                       placedScreen("locked-feature-paywall", placement: "locked_feature")]))
        guard case .show(let paywall) = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("locked_feature に出なかった")
            return
        }
        await harness.engine.screenShown(paywall)
        harness.clock.advance(by: 30)
        guard case .show = await harness.engine.decideScreen(placement: "after_decline") else {
            Issue.record("断った後の申し出が、断ったペイウォールで止まった")
            return
        }
    }

    @Test func anOverlayBannerReadsItsDismissSeconds() async throws {
        let harness = Harness()
        await harness.load(triggerSet([]))
        let banner = try #require(harness.engine.set?.screens["welcome_back_banner_v1"])
        #expect(banner.presentation == "overlay")
        #expect(banner.dismissAfterSeconds == 4)
        #expect(banner.isPopup)
        let spec = try #require(CampaignScreenMapping.spec(banner))
        #expect(spec.isOverlay)
        #expect(!spec.isInline)
        #expect(spec.dismissAfterSeconds == 4)
    }
}

extension CampaignSetLoader {
    static func loadedSet(_ data: Data) -> CampaignSet {
        guard case .loaded(let set, _) = load(data, registry: CampaignRegistry(placements: [], actions: [:], facts: [:], assets: [])) else {
            fatalError("set did not load")
        }
        return set
    }
}
