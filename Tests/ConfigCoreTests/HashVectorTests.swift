import ConfigCore
import Foundation
import Testing

struct HashVectorTests {
    static func vectors(_ name: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: casesDirectory.appending(path: "experiment/\(name).json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(object["vectors"] as? [[String: Any]])
    }

    @Test func hash32MatchesTheSharedVectors() throws {
        for vector in try Self.vectors("hash32") {
            let input = try #require(vector["input"] as? String)
            let expected = try #require((vector["hash32"] as? NSNumber)?.uint32Value)
            #expect(ConfigVariant.hash32(input) == expected, "\(input)")
        }
    }

    @Test func globalHoldoutMatchesTheSharedVectors() throws {
        for vector in try Self.vectors("global-holdout") {
            let input = try #require(vector["input"] as? [String: Any])
            let expect = try #require(vector["expect"] as? [String: Any])
            let project = try #require(input["project"] as? String)
            let person = try #require(input["person_id"] as? String)
            let internalDevice = try #require(input["internal"] as? Bool)
            #expect(ConfigVariant.hash32(try #require(vector["key"] as? String)) == (vector["hash32"] as? NSNumber)?.uint32Value)
            #expect(ConfigVariant.inGlobalHoldout(project: project, person: person, internalDevice: internalDevice)
                    == (expect["held_out"] as? Bool), "\(input)")
        }
    }
}
