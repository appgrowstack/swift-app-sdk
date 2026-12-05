import CampaignCore
import CampaignTesting
import CryptoKit
import Foundation
import Testing

private let shaA = String(repeating: "a", count: 64)
private let shaB = String(repeating: "b", count: 64)

nonisolated(unsafe) private let screens: [String: Any] = [
    "paywall_current_v1": ["sha256": shaA, "kind": "paywall", "min_host": ["ios": "0.1.0"], "fallback": "app", "facts": ["habit_name"]],
    "paywall_dark_gold_v1": ["sha256": shaB, "kind": "paywall", "fallback": "paywall_current_v1", "dismiss": ["swipe": false]],
    "broken": ["sha256": "nothex", "kind": "paywall"],
]

nonisolated(unsafe) private let pricing: [String: Any] = ["tiers": [
    ["id": "t4800", "offering": "tier_4800"], ["id": "t6000", "offering": "no_trial", "default": true], ["id": "bad"],
]]

private func screenCampaign(_ overrides: [String: Any] = [:]) -> [String: Any] {
    var campaign: [String: Any] = [
        "id": "paywall_locked_feature", "type": "screen", "status": "active",
        "placements": ["locked_feature"],
        "audience": ["all": [["segment": "paid", "not": true]]],
        "variants": [["id": "current", "screen": "paywall_current_v1", "weight": 0],
                     ["id": "dark_gold", "screen": "paywall_dark_gold_v1", "weight": 50]],
        "holdout": 0,
        "hypothesis": "hyp_1", "decision": ["metric": "paywall_closed_within_3s"], "review": ["review_by": "2026-12-26"],
    ]
    for (key, value) in overrides { campaign[key] = value }
    return campaign
}

private func screenSet(_ campaigns: [[String: Any]] = [screenCampaign()], allocations: [String: Any] = [:]) -> Data {
    Fixture.set([], extra: ["screen_campaigns": campaigns, "screens": screens, "pricing": pricing, "allocations": allocations])
}

@MainActor
struct CampaignScreenTests {
    @Test func readsScreensAndPricing() async throws {
        let harness = Harness()
        await harness.load(screenSet())
        let set = try #require(harness.engine.set)
        #expect(set.screens.keys.sorted() == ["paywall_current_v1", "paywall_dark_gold_v1"])
        #expect(set.screens["paywall_current_v1"] == CampaignScreen(id: "paywall_current_v1", sha256: shaA, kind: "paywall",
                                                                    minHost: "0.1.0", fallback: "app", facts: ["habit_name"]))
        #expect(set.screens["paywall_dark_gold_v1"]?.swipe == false)
        #expect(set.priceTiers == [CampaignPriceTier(id: "t4800", offering: "tier_4800"),
                                   CampaignPriceTier(id: "t6000", offering: "no_trial", isDefault: true)])
        #expect(set.campaigns.map(\.id) == ["paywall_locked_feature"])
    }

    @Test func aCampaignWithOneVariantIsShownWithoutAnExperiment() async throws {
        let harness = Harness()
        await harness.load(screenSet([screenCampaign([
            "variants": [["id": "current", "screen": "paywall_current_v1", "weight": 100]],
        ])]))
        #expect(harness.engine.set?.campaigns.map(\.id) == ["paywall_locked_feature"])
        let decision = await harness.engine.decideScreen(placement: "locked_feature", facts: ["habit_name": "Run"])
        guard case .show(let choice) = decision else {
            Issue.record("no screen: \(decision)")
            return
        }
        #expect(choice.variant == "current")
        #expect(choice.screen.sha256 == shaA)
    }

    @Test func aScreenCampaignFromTheCoreSetIsPlaced() async throws {
        let data = try Data(contentsOf: casesDirectory.appending(path: "inapp/screen-single-variant.json"))
        let shared = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let set = try JSONSerialization.data(withJSONObject: try #require(shared["set"]))
        let harness = Harness(person: try #require(shared["person"] as? String))
        await harness.load(set)
        #expect(harness.engine.set?.campaigns.map(\.id).contains("paywall-locked-feature") == true)
        #expect(!harness.recorder.events(named: "campaign_rejected").contains { $0.parameters["campaign"] == .string("paywall-locked-feature") })
        let decision = await harness.engine.decideScreen(placement: "locked_feature")
        guard case .show(let choice) = decision else {
            Issue.record("no screen: \(decision)")
            return
        }
        #expect(choice.campaign == "paywall-locked-feature")
        #expect(choice.variant == "plan_cards")
        #expect(choice.screen.sha256 == String(repeating: "a", count: 64))
    }

    @Test func aPlacementPicksTheWeightedVariantAndRecordsIt() async throws {
        let harness = Harness(assignmentSource: "app_transaction")
        await harness.load(screenSet())
        let decision = await harness.engine.decideScreen(placement: "locked_feature", facts: ["habit_name": "Run"])
        guard case .show(let choice) = decision else {
            Issue.record("no screen: \(decision)")
            return
        }
        #expect(choice.campaign == "paywall_locked_feature")
        #expect(choice.variant == "dark_gold")
        #expect(choice.screen.sha256 == shaB)
        #expect(choice.placement == "locked_feature")
        let eligible = try #require(harness.recorder.events(named: "campaign_eligible").first)
        #expect(eligible.parameters["trigger"] == .string("locked_feature"))
        #expect(eligible.parameters["variant"] == .string("dark_gold"))
        #expect(eligible.parameters["assignment_source"] == .string("app_transaction"))

        await harness.engine.screenShown(choice)
        #expect(harness.recorder.events(named: "campaign_shown").first?.parameters["screen"] == .string("paywall_dark_gold_v1"))
        await harness.engine.screenFinished(choice, purchased: true)
        #expect(harness.recorder.events(named: "campaign_action_completed").first?.parameters["action"] == .string("purchase"))

        #expect(await harness.engine.decideScreen(placement: "trial_end") == .none)
        let paid = Harness()
        paid.segments.value = ["paid"]
        await paid.load(screenSet())
        #expect(await paid.engine.decideScreen(placement: "locked_feature") == .none)
    }

    @Test func autoAllocationUsesTheSetsWeights() async {
        let harness = Harness()
        await harness.load(screenSet([screenCampaign(["allocation": "auto"])],
                                     allocations: ["paywall_locked_feature": ["weights": [10, 0], "policy_version": 7]]))
        guard case .show(let choice) = await harness.engine.decideScreen(placement: "locked_feature") else {
            Issue.record("no screen")
            return
        }
        #expect(choice.variant == "current")
        #expect(harness.recorder.events(named: "campaign_eligible").first?.parameters["policy_version"] == .int(7))
    }

    @Test func theHoldoutGetsTheAppsOwnScreen() async {
        let person = (0..<500).map { "user-\($0)" }.first {
            CampaignHash.side(project: "gamification-app", person: $0, campaign: "paywall_locked_feature", holdout: 0.5,
                              internalDevice: false) == .holdout
        }!
        let harness = Harness(person: person)
        await harness.load(screenSet([screenCampaign(["holdout": 0.5])]))
        #expect(await harness.engine.decideScreen(placement: "locked_feature") == .holdout(campaign: "paywall_locked_feature"))
        #expect(harness.recorder.events(named: "campaign_eligible").first?.parameters["side"] == .string("holdout"))
    }

    @Test func aVariantNamingAnUnknownScreenRejectsTheCampaign() async {
        let harness = Harness()
        await harness.load(screenSet([screenCampaign(["variants": [
            ["id": "a", "screen": "paywall_current_v1", "weight": 1], ["id": "b", "screen": "broken", "weight": 1],
        ]])]))
        #expect(harness.engine.set?.campaigns.isEmpty == true)
        #expect(harness.recorder.events(named: "campaign_rejected").first?.parameters["reason"] == .string("unknown_screen"))
    }

    @Test func aSetWhoseSignatureDoesNotMatchIsNotUsed() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [CampaignSigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let unsigned = screenSet()
        var object = try #require(try JSONSerialization.jsonObject(with: unsigned) as? [String: Any])
        let signature = try key.signature(for: try #require(CampaignSignature.canonical(unsigned)))
        object["signature"] = signature.base64EncodedString()
        object["key_id"] = "k1"
        let signed = try JSONSerialization.data(withJSONObject: object)

        let good = Harness(publicKeys: keys)
        await good.load(signed)
        #expect(good.engine.set?.campaigns.count == 1)

        let bad = Harness(publicKeys: keys)
        await bad.load(unsigned)
        #expect(bad.engine.set == nil)
        #expect(bad.recorder.events(named: "campaign_rejected").first?.parameters["reason"] == .string("bad_signature"))
    }
}
