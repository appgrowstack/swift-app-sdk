import CampaignCore
import CampaignTesting
import Foundation
import Testing

@MainActor
struct CampaignSegmentTests {
    @Test func audienceReadsSegments() async {
        let audience: [String: Any] = ["all": [["segment": "power_free"], ["segment": "interview_2026_12", "not": true]]]
        let set = Fixture.set([Fixture.campaign(["holdout": NSNull(), "audience": audience])])

        let outside = Harness()
        await outside.load(set)
        await outside.engine.receive(Fixture.paywallClosed)
        #expect(outside.engine.presenting == nil)

        let inside = Harness()
        inside.segments.value = ["power_free"]
        await inside.load(set)
        await inside.engine.receive(Fixture.paywallClosed)
        #expect(inside.engine.presenting != nil)

        let excluded = Harness()
        excluded.segments.value = ["power_free", "interview_2026_12"]
        await excluded.load(set)
        await excluded.engine.receive(Fixture.paywallClosed)
        #expect(excluded.engine.presenting == nil)
    }

    @Test func aSegmentWrittenWronglyRejectsTheCampaign() async {
        let harness = Harness()
        await harness.load(Fixture.set([Fixture.campaign(["audience": ["segment": "power_free", "not": "yes"]])]))
        #expect(harness.engine.set?.campaigns.isEmpty == true)
        #expect(harness.recorder.events(named: "campaign_rejected").first?.parameters["reason"] == .string("invalid"))
    }

    @Test func eligibleCarriesNoVariantNorAssignmentSource() async {
        let harness = Harness()
        await harness.load()
        await harness.engine.receive(Fixture.paywallClosed)
        let eligible = harness.recorder.events(named: "campaign_eligible").first
        #expect(eligible != nil)
        #expect(eligible?.parameters["assignment_source"] == nil)
        #expect(eligible?.parameters["variant"] == nil)
    }
}
