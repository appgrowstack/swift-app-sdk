import CampaignCore
import CampaignTesting
import CryptoKit
import ExperimentCore
import Foundation
import RulesCore
import Testing

private let shaA = String(repeating: "a", count: 64)
private let shaB = String(repeating: "b", count: 64)

nonisolated(unsafe) private let screens: [String: Any] = [
    "paywall_current_v1": ["sha256": shaA, "script_sha256": scriptHash, "kind": "paywall", "min_host": ["ios": "0.1.0"], "fallback": "skip", "facts": ["habit_name"]],
    "paywall_dark_gold_v1": ["sha256": shaB, "script_sha256": scriptHash, "kind": "paywall", "fallback": "paywall_current_v1", "dismiss": ["swipe": false],
                             "presentation": "sheet", "close": "end"],
    "paywall_unknown_close": ["sha256": shaA, "script_sha256": scriptHash, "kind": "paywall", "close": "middle"],
    "broken": ["sha256": "nothex", "script_sha256": scriptHash, "kind": "paywall"],
    "without_script_hash": ["sha256": shaA, "kind": "paywall"],
]

nonisolated(unsafe) private let pricing: [String: Any] = ["tiers": [
    ["id": "t4800", "offering": "tier_4800"], ["id": "t6000", "offering": "no_trial", "default": true], ["id": "bad"],
]]

private func screenCampaign(_ overrides: [String: Any] = [:]) -> [String: Any] {
    var campaign: [String: Any] = [
        "id": "paywall_locked_feature", "type": "screen", "status": "active",
        "placements": ["locked_feature"],
        "audience": ["all": [["segment": "paid", "not": true]]],
        "screen": "paywall_dark_gold_v1",
        "layer": "paywall_locked_feature", "holdout": NSNull(),
        "review": ["review_by": "2026-12-26"],
    ]
    for (key, value) in overrides { campaign[key] = value }
    return campaign
}

private func screenSet(_ campaigns: [[String: Any]] = [screenCampaign()]) -> Data {
    Fixture.set([], extra: ["screen_campaigns": campaigns, "screens": screens, "pricing": pricing])
}

final class ParamBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]
    private var shown: [String] = []

    init(_ values: [String: String]) { self.values = values }

    var exposed: [String] { lock.withLock { shown } }

    var params: CampaignParams {
        CampaignParams(read: { key, _ in self.lock.withLock { self.values[key] } },
                       expose: { key in self.lock.withLock { self.shown.append(key) } })
    }
}

@MainActor
struct CampaignScreenTests {
    @Test func readsScreensAndPricing() async throws {
        let harness = Harness()
        await harness.load(screenSet())
        let set = try #require(harness.engine.set)
        #expect(set.screens.keys.sorted() == ["paywall_current_v1", "paywall_dark_gold_v1", "paywall_unknown_close"])
        #expect(set.screens["paywall_dark_gold_v1"]?.close == "end")
        #expect(set.screens["paywall_current_v1"]?.close == nil)
        #expect(set.screens["paywall_unknown_close"]?.close == nil)
        #expect(set.screens["paywall_current_v1"] == CampaignScreen(id: "paywall_current_v1", sha256: shaA, kind: "paywall",
                                                                    minHost: "0.1.0", fallback: "skip", facts: ["habit_name"],
                                                                    scriptSHA256: scriptHash))
        #expect(set.screens["paywall_dark_gold_v1"]?.swipe == false)
        #expect(set.screens["paywall_dark_gold_v1"]?.presentation == "sheet")
        #expect(set.screens["paywall_current_v1"]?.presentation == "full")
        #expect(set.priceTiers == [CampaignPriceTier(id: "t4800", offering: "tier_4800"),
                                   CampaignPriceTier(id: "t6000", offering: "no_trial", isDefault: true)])
        #expect(set.campaigns.map(\.id) == ["paywall_locked_feature"])
    }

    @Test func aScreenCampaignFromTheCoreSetIsPlaced() async throws {
        let data = try Data(contentsOf: casesDirectory.appending(path: "inapp/screen-campaign-one-screen.json"))
        let shared = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let set = try JSONSerialization.data(withJSONObject: try #require(shared["set"]))
        let harness = Harness(person: try #require(shared["person"] as? String))
        await harness.load(set)
        #expect(!harness.recorder.events(named: "campaign_rejected").contains { $0.parameters["campaign"] == .string("paywall-locked-feature") })
        let decision = await harness.engine.decideScreen(placement: "locked_feature")
        guard case .show(let choice) = decision else {
            Issue.record("no screen: \(decision)")
            return
        }
        #expect(choice.campaign == "paywall-locked-feature")
        #expect(choice.screen.id == "paywall_plan_cards_v1")
        #expect(choice.params.isEmpty)
    }

    @Test func aPlacementShowsTheCampaignsScreenAndRecordsIt() async throws {
        let harness = Harness()
        await harness.load(screenSet())
        let decision = await harness.engine.decideScreen(placement: "locked_feature", facts: ["habit_name": "Run"])
        guard case .show(let choice) = decision else {
            Issue.record("no screen: \(decision)")
            return
        }
        #expect(choice.campaign == "paywall_locked_feature")
        #expect(choice.screen.sha256 == shaB)
        #expect(choice.placement == "locked_feature")
        let eligible = try #require(harness.recorder.events(named: "campaign_eligible").first)
        #expect(eligible.parameters["trigger"] == .string("locked_feature"))
        #expect(eligible.parameters["variant"] == nil)
        #expect(eligible.parameters["assignment_source"] == nil)

        await harness.engine.screenShown(choice)
        let shown = try #require(harness.recorder.events(named: "campaign_shown").first)
        #expect(shown.parameters["screen"] == nil)
        #expect(shown.parameters["variant"] == nil)
        harness.engine.screenPresented(choice, CampaignScreenPresented(screen: "paywall_dark_gold_v1", render: .prepared, miss: .none,
                                                                       registerMs: 30, decideMs: 42, readyMs: 44, presentMs: 45,
                                                                       presentedMs: 520))
        let presented = try #require(harness.recorder.events(named: "campaign_presented").first)
        #expect(presented.parameters == [
            "campaign": "paywall_locked_feature", "set_version": shown.parameters["set_version"]!, "trigger": "locked_feature",
            "placement": "locked_feature", "screen": "paywall_dark_gold_v1", "render": "prepared", "miss": "none", "register_ms": .int(30),
            "decide_ms": .int(42), "ready_ms": .int(44), "present_ms": .int(45), "presented_ms": .int(520),
        ])
        harness.engine.screenPresented(choice, CampaignScreenPresented(screen: "paywall_dark_gold_v1", render: .fallback, miss: .notPrepared,
                                                                       fallbackReason: .notReady, registerMs: 30, decideMs: 42, presentMs: 45))
        let fellBack = try #require(harness.recorder.events(named: "campaign_presented").last)
        #expect(fellBack.parameters["fallback_reason"] == .string("not_ready"))
        #expect(fellBack.parameters["render"] == .string("fallback"))
        await harness.engine.screenFinished(choice, purchased: true)
        #expect(harness.recorder.events(named: "campaign_action_completed").first?.parameters["action"] == .string("purchase"))

        #expect(await harness.engine.decideScreen(placement: "trial_end") == .none)
        let paid = Harness()
        paid.segments.value = ["paid"]
        await paid.load(screenSet())
        #expect(await paid.engine.decideScreen(placement: "locked_feature") == .none)
    }

    @Test func aPeekDecidesTheSameScreenWithoutRecordingOrCounting() async throws {
        let harness = Harness()
        await harness.load(screenSet())
        let before = harness.recorder.names
        let peeked = await harness.engine.peekScreen(placement: "locked_feature", facts: ["habit_name": "Run"])
        let again = await harness.engine.peekScreen(placement: "locked_feature", facts: ["habit_name": "Run"])
        #expect(harness.recorder.names == before)
        guard case .show(let peekedChoice) = peeked else {
            Issue.record("no screen: \(peeked)")
            return
        }
        #expect(again == peeked)
        let decided = await harness.engine.decideScreen(placement: "locked_feature", facts: ["habit_name": "Run"])
        #expect(decided == .show(peekedChoice))
        #expect(harness.recorder.events(named: "campaign_eligible").count == 1)
    }

    @Test func signalWhereShowsTheScreenOnlyAfterTheSignalItNames() async {
        let harness = Harness()
        await harness.load(screenSet([screenCampaign([
            "placements": ["after_decline"], "signal_where": ["prop": "placement", "eq": "locked_feature"],
        ])]))
        #expect(await harness.engine.decideScreen(placement: "after_decline", signal: ["placement": "onboarding_end"]) == .none)
        #expect(await harness.engine.decideScreen(placement: "after_decline") == .none)
        guard case .show(let choice) = await harness.engine.decideScreen(placement: "after_decline", signal: ["placement": "locked_feature"]) else {
            Issue.record("signal_where に合う合図で出なかった")
            return
        }
        #expect(choice.campaign == "paywall_locked_feature")
    }

    @Test func aPeekAtAHoldoutCountsNothing() async {
        let person = (0..<500).map { "user-\($0)" }.first {
            ExperimentHoldout.side(project: "gamification-app", assignmentID: $0, layer: "paywall_locked_feature",
                                   holdout: ExperimentHoldout.range(from: 0, to: 500), internalDevice: false).side == .holdout
        }!
        let harness = Harness(person: person)
        await harness.load(screenSet([screenCampaign(["holdout": [0, 500]])]))
        let before = harness.recorder.names
        #expect(await harness.engine.peekScreen(placement: "locked_feature") == .holdout(campaign: "paywall_locked_feature"))
        #expect(harness.recorder.names == before)
        #expect(await harness.engine.decideScreen(placement: "locked_feature") == .holdout(campaign: "paywall_locked_feature"))
        #expect(harness.recorder.events(named: "campaign_eligible").count == 1)
    }

    @Test func aScreenParameterPicksTheScreenAndIsExposedWhenShown() async throws {
        let box = ParamBox(["paywall.screen": "paywall_current_v1"])
        let harness = Harness(params: box.params)
        await harness.load(screenSet([screenCampaign(["screen": ["param": "paywall.screen"]])]))
        guard case .show(let choice) = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("no screen")
            return
        }
        #expect(choice.screen.id == "paywall_current_v1")
        #expect(choice.params == ["paywall.screen"])
        #expect(box.exposed.isEmpty)
        await harness.engine.screenShown(choice)
        #expect(box.exposed == ["paywall.screen"])
    }

    @Test func aScreenParameterWithoutAKnownScreenShowsNothing() async {
        let harness = Harness(params: ParamBox(["paywall.screen": "nope"]).params)
        await harness.load(screenSet([screenCampaign(["screen": ["param": "paywall.screen"]])]))
        #expect(await harness.engine.decideScreen(placement: "locked_feature") == .none)
        let none = Harness()
        await none.load(screenSet([screenCampaign(["screen": ["param": "paywall.screen"]])]))
        #expect(await none.engine.decideScreen(placement: "locked_feature") == .none)
    }

    @Test func theHoldoutGetsTheAppsOwnScreen() async {
        let person = (0..<500).map { "user-\($0)" }.first {
            ExperimentHoldout.side(project: "gamification-app", assignmentID: $0, layer: "paywall_locked_feature",
                                   holdout: ExperimentHoldout.range(from: 0, to: 500), internalDevice: false).side == .holdout
        }!
        let harness = Harness(person: person)
        await harness.load(screenSet([screenCampaign(["holdout": [0, 500]])]))
        #expect(await harness.engine.decideScreen(placement: "locked_feature") == .holdout(campaign: "paywall_locked_feature"))
        #expect(harness.recorder.events(named: "campaign_eligible").first?.parameters["side"] == .string("holdout"))
    }

    @Test func aPreviewSkipsTheAudienceAndTheHoldout() async throws {
        let person = (0..<500).map { "user-\($0)" }.first {
            ExperimentHoldout.side(project: "gamification-app", assignmentID: $0, layer: "paywall_locked_feature",
                                   holdout: ExperimentHoldout.range(from: 0, to: 500), internalDevice: false).side == .holdout
        }!
        let harness = Harness(person: person)
        harness.segments.value = ["paid"]
        await harness.load(screenSet([screenCampaign(["holdout": [0, 500]])]))
        #expect(await harness.engine.decideScreen(placement: "locked_feature") == .none)
        harness.engine.preview = CampaignPreview.parse("paywall_locked_feature")
        guard case .show(let choice) = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("no preview")
            return
        }
        #expect(choice.screen.id == "paywall_dark_gold_v1")
        #expect(harness.recorder.events(named: "campaign_eligible").isEmpty)
    }

    @Test func aPreviewCanSwapTheScreenButOnlyForAScreenInTheSet() async {
        let harness = Harness()
        await harness.load(screenSet())
        harness.engine.preview = CampaignPreview.parse("paywall_locked_feature=paywall_current_v1")
        guard case .show(let choice) = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("no preview")
            return
        }
        #expect(choice.screen.id == "paywall_current_v1")
        harness.engine.preview = CampaignPreview.parse("paywall_locked_feature=missing_v1,unknown_campaign")
        guard case .show(let fallback) = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("the normal rules should still show the campaign")
            return
        }
        #expect(fallback.screen.id == "paywall_dark_gold_v1")
        #expect(!harness.recorder.events(named: "campaign_eligible").isEmpty)
        #expect(await harness.engine.decideScreen(placement: "trial_end") == .none)
    }

    @Test func aPreviewIsReadFromAShortList() {
        #expect(CampaignPreview.parse("a,b=s_1, c ").entries == [.init(campaign: "a"), .init(campaign: "b", screen: "s_1"), .init(campaign: "c")])
        #expect(CampaignPreview.parse("bad id,=x,a=b=c").entries.isEmpty)
        #expect(CampaignPreview.parse(nil).isEmpty)
    }

    @Test func anUnknownScreenOrTheOldVariantsRejectTheCampaign() async {
        let harness = Harness()
        await harness.load(screenSet([screenCampaign(["screen": "broken"])]))
        #expect(harness.engine.set?.campaigns.isEmpty == true)
        #expect(harness.recorder.events(named: "campaign_rejected").first?.parameters["reason"] == .string("unknown_screen"))
        let old = Harness()
        var campaign = screenCampaign()
        campaign["screen"] = nil
        campaign["variants"] = [["id": "a", "screen": "paywall_current_v1", "weight": 1]]
        await old.load(screenSet([campaign]))
        #expect(old.engine.set?.campaigns.isEmpty == true)
    }

    @Test func aSetWhoseSignatureDoesNotMatchIsNotUsed() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [SigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let unsigned = screenSet()
        var object = try #require(try JSONSerialization.jsonObject(with: unsigned) as? [String: Any])
        let signature = try key.signature(for: SetSignature.canonical(#require(JSONValue.parse(unsigned))))
        object["signature"] = signature.base64EncodedString()
        object["key_id"] = "k1"
        let signed = try JSONSerialization.data(withJSONObject: object)

        let good = Harness(fetcher: FakeCampaignSetFetcher(signingKeys: keys))
        await good.load(signed)
        #expect(good.engine.set?.campaigns.count == 1)

        let bad = Harness(fetcher: FakeCampaignSetFetcher(signingKeys: keys))
        await bad.load(unsigned)
        #expect(bad.engine.set == nil)
        #expect(bad.recorder.events(named: "campaign_rejected").first?.parameters["reason"] == .string("bad_signature"))
    }

    @Test func theUnsignedSetShippedInTheAppIsUsedButNotSaved() async throws {
        let keys = [SigningKey(id: "k1", publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)]
        let box = Harness(fetcher: FakeCampaignSetFetcher([.bundled(screenSet(), etag: "\"bundled-1\"")], signingKeys: keys))
        await box.engine.refresh()
        #expect(box.engine.set?.campaigns.count == 1)
        #expect(await box.storage.loadSet() == nil)
        #expect(await box.storage.loadState()?.etag == nil)
        #expect(box.recorder.events(named: "campaign_rejected").isEmpty)
    }
}
