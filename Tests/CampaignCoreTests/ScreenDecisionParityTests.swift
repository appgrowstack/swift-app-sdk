@testable import CampaignCore
import CampaignTesting
import Foundation
import RulesCore
import Testing

private struct ScreenDecisionTable: Decodable {
    struct Case: Decodable {
        let name: String
        let campaigns: [JSONValue]
        let steps: [Step]
        let records: [Record]
    }

    struct Step: Decodable {
        struct Expect: Decodable { let show: String? }
        let event: String?
        let advance_hours: Double?
        let decide: String?
        let signal: [String: String]?
        let expect: Expect?
        let shown: Bool?
    }

    struct Record: Decodable, Equatable {
        let name: String
        let campaign: String
        let reason: String?
        let params: [String: JSONValue]?
    }

    let project: String
    let person: String
    let screens: JSONValue
    let cases: [Case]
}

@MainActor
struct ScreenDecisionParityTests {
    private static let compared: Set<String> = ["campaign_eligible", "campaign_skipped", "campaign_shown"]

    @Test func screensAreDecidedAndRecordedAsInTheTableSharedWithKotlin() async throws {
        let file = casesDirectory.deletingLastPathComponent().appending(path: "Parity/screen-decisions.json")
        let table = try JSONDecoder().decode(ScreenDecisionTable.self, from: Data(contentsOf: file))
        for item in table.cases {
            let harness = Harness(person: table.person)
            await harness.load(try set(item, in: table))
            var choice: CampaignScreenChoice?
            for step in item.steps {
                if let hours = step.advance_hours { harness.clock.advance(by: hours * 3600) }
                if let event = step.event { await harness.engine.receive(CampaignObservedEvent(name: event)) }
                if let placement = step.decide {
                    let signal = (step.signal ?? [:]).mapValues(CampaignValue.string)
                    let decision = await harness.engine.decideScreen(placement: placement, signal: signal)
                    if case .show(let shown) = decision { choice = shown } else { choice = nil }
                    #expect(choice?.campaign == step.expect?.show, "\(item.name)")
                }
                if step.shown == true, let choice { await harness.engine.screenShown(choice) }
            }
            #expect(records(harness, like: item.records) == item.records, "\(item.name)")
        }
    }

    private func set(_ item: ScreenDecisionTable.Case, in table: ScreenDecisionTable) throws -> Data {
        try JSONEncoder().encode(JSONValue.object([
            "schema_version": .int(1), "project": .string(table.project), "version": .int(1), "published_at": .int(1), "policy": .object([:]),
            "targets": .object([:]), "campaigns": .array([]), "screens": table.screens, "screen_campaigns": .array(item.campaigns),
        ]))
    }

    private func records(_ harness: Harness, like expected: [ScreenDecisionTable.Record]) -> [ScreenDecisionTable.Record] {
        let events = harness.recorder.events.filter { Self.compared.contains($0.name) }
        return events.enumerated().map { index, event in
            let params = event.parameters.mapValues(\.json)
            let wantsParams = expected.indices.contains(index) && expected[index].params != nil
            return .init(name: event.name, campaign: params["campaign"]?.string ?? "", reason: params["reason"]?.string,
                         params: wantsParams ? params : nil)
        }
    }
}
