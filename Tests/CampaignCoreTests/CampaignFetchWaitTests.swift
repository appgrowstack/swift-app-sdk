import CampaignCore
import CampaignTesting
import Foundation
import RulesCore
import Testing

private actor HeldFetcher: CampaignSetFetching {
    nonisolated let signingKeys: [SigningKey] = []
    private var answers: [Data?] = []
    private var waiters: [CheckedContinuation<Data?, Never>] = []
    private(set) var asks = 0

    func answer(_ data: Data?) {
        if waiters.isEmpty { answers.append(data) } else { waiters.removeFirst().resume(returning: data) }
    }

    func fetch(etag: String?) async throws -> CampaignFetchResult {
        asks += 1
        let data = answers.isEmpty ? await withCheckedContinuation { waiters.append($0) } : answers.removeFirst()
        guard let data else { throw URLError(.notConnectedToInternet) }
        return .bundled(data, etag: nil)
    }
}

@MainActor
struct CampaignFetchWaitTests {
    private let fetcher = HeldFetcher()

    private func engine() -> CampaignEngine {
        CampaignEngine(
            fetcher: fetcher, storage: InMemoryCampaignStorage(),
            context: CampaignContext(appVersion: "3.3.0", build: "330", channel: "appstore", lang: "ja", region: "JP"),
            person: { "user-6" }, placements: [], record: { _ in }, clock: FakeCampaignClock(Fixture.start), images: FakeImagePrefetcher()
        )
    }

    private func set(_ id: String, event: String? = nil) -> Data {
        var campaign: [String: Any] = [
            "id": id, "type": "screen", "status": "active", "placements": ["locked"], "screen": "paywall", "layer": id, "holdout": NSNull(),
        ]
        if let event {
            campaign.merge([
                "placements": ["on_event"], "priority": 1, "starts_at": NSNull(), "ends_at": NSNull(),
                "app_version": ["ios": ["min": "0.0", "exclude": [String]()]],
                "limits": ["max_shown": 4, "min_hours_between": 0, "after_dismiss_days": 0, "after_action_days": NSNull()],
                "triggers": [["id": "done", "event": event, "where": NSNull(), "wait_seconds": 0]],
            ]) { $1 }
        }
        return Fixture.set([], extra: [
            "screen_campaigns": [campaign],
            "screens": ["paywall": ["sha256": String(repeating: "a", count: 64), "script_sha256": scriptHash, "kind": event == nil ? "paywall" : "modal", "fallback": "skip"]],
        ])
    }

    private func shown(_ decision: CampaignScreenDecision) -> String? {
        guard case .show(let choice) = decision else { return nil }
        return choice.campaign
    }

    @Test func theSetOnHandDecidesWhileANewOneIsFetched() async {
        let engine = engine()
        await fetcher.answer(set("old"))
        await engine.refresh()
        let refreshing = Task { await engine.refresh() }
        while await fetcher.asks < 2 { await Task.yield() }
        #expect(shown(await engine.decideScreen(placement: "locked")) == "old")
        await fetcher.answer(set("new"))
        await refreshing.value
        #expect(shown(await engine.decideScreen(placement: "locked")) == "new")
    }

    @Test func theFirstLaunchWaitsForTheSetForOneSecondAtMost() async {
        let slow = engine()
        let started = ContinuousClock.now
        #expect(await slow.decideScreen(placement: "locked") == .none)
        let waited = ContinuousClock.now - started
        #expect(waited >= .milliseconds(900))
        #expect(waited < .seconds(5))
        await fetcher.answer(nil)
        let quick = engine()
        let decision = Task { await quick.decideScreen(placement: "locked") }
        while await fetcher.asks < 2 { await Task.yield() }
        await fetcher.answer(set("first"))
        #expect(shown(await decision.value) == "first")
    }

    @Test func anEventHeardBeforeTheFirstSetIsDecidedWhenTheSetArrives() async {
        let engine = engine()
        var opened: [String] = []
        engine.presentScreen = { opened.append($0.campaign) }
        let received = Task { await engine.receive(CampaignObservedEvent(name: "habit_achieved")) }
        while await fetcher.asks < 1 { await Task.yield() }
        #expect(opened.isEmpty)
        await fetcher.answer(set("habit", event: "habit_achieved"))
        await received.value
        #expect(opened == ["habit"])
    }
}
