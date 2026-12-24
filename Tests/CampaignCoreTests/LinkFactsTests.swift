import Foundation
import RulesCore
import Testing
@testable import CampaignCore

struct LinkFactsTests {
    static func audienceCase(_ audience: JSONValue, deviceFacts: [String: JSONValue]) throws -> [String: JSONValue] {
        var json = try #require(JSONValue.parse(Data(contentsOf: SharedCasesTests.directory.appending(path: "audience-sdk-fact.json")))?.object)
        var set = try #require(json["set"]?.object)
        var campaigns = try #require(set["campaigns"]?.array)
        var campaign = try #require(campaigns.first?.object)
        campaign["audience"] = audience
        campaigns[0] = .object(campaign)
        set["campaigns"] = .array(campaigns)
        json["set"] = .object(set)
        json["device_facts"] = .object(deviceFacts)
        return json
    }

    @Test func linkFactsAreSDKFactsTheAppDoesNotRegister() {
        for name in ["acq_channel", "acq_kind", "acq_campaign", "acq_matched_by", "acq_route", "last_link_channel", "last_link_route"] {
            #expect(CampaignRegistry.sdkFacts[name] == .init(type: .string, source: .device), "\(name)")
        }
        #expect(CampaignRegistry.sdkFacts["days_since_link_open"] == .init(type: .int, source: .device))
    }

    @Test func anAudienceOnTheAcquisitionKindReadsTheDeviceValue() async throws {
        let audience = JSONValue.object(["fact": .string("acq_kind"), "eq": .string("web_search")])
        let matched = try await SharedCasesTests.run(Self.audienceCase(audience, deviceFacts: ["acq_kind": .string("web_search")]))
        let other = try await SharedCasesTests.run(Self.audienceCase(audience, deviceFacts: ["acq_kind": .string("social")]))
        let missing = try await SharedCasesTests.run(Self.audienceCase(audience, deviceFacts: [:]))
        #expect(matched.show == "trial-2days-after-feature")
        #expect(other.show == nil)
        #expect(missing.show == nil)
    }
}
