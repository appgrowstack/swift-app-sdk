import Foundation
import Testing
@testable import CampaignCore

struct GlobalHoldoutVectorTests {
    @Test func globalHoldoutMatchesTheSharedVectors() throws {
        let data = try Data(contentsOf: casesDirectory.appending(path: "experiment/global-holdout.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let vectors = try #require(object["vectors"] as? [[String: Any]])
        #expect(!vectors.isEmpty)
        for vector in vectors {
            let input = try #require(vector["input"] as? [String: Any])
            let expect = try #require(vector["expect"] as? [String: Any])
            let project = try #require(input["project"] as? String)
            let person = try #require(input["person_id"] as? String)
            let internalDevice = try #require(input["internal"] as? Bool)
            let unit = CampaignHash.globalUnit(project: project, person: person)
            #expect(CampaignHash.round6(unit) == (expect["unit"] as? NSNumber)?.doubleValue, "\(input)")
            let heldOut = !internalDevice && unit < CampaignHash.globalHoldout
            #expect(heldOut == (expect["held_out"] as? Bool), "\(input)")
        }
    }
}
