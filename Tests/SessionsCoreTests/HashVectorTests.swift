import Foundation
import Testing
@testable import SessionsCore

struct HashVectorTests {
    @Test func hash32MatchesTheSharedVectors() throws {
        let data = try Data(contentsOf: casesDirectory.appending(path: "experiment/hash32.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let vectors = try #require(object["vectors"] as? [[String: Any]])
        #expect(!vectors.isEmpty)
        for vector in vectors {
            let input = try #require(vector["input"] as? String)
            let expected = try #require((vector["hash32"] as? NSNumber)?.uint32Value)
            #expect(SessionRules.hash32(input) == expected, "\(input)")
        }
    }
}
