import CampaignCore
import Foundation
import Testing

struct CampaignSignatureCaseTests {
    @Test func theSharedSigningCase() throws {
        let url = casesDirectory.appending(path: "signing/set.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let set = try #require(json["set"] as? [String: Any])
        let setData = try JSONSerialization.data(withJSONObject: set)
        let canonical = try #require(CampaignSignature.canonical(setData))
        #expect(String(decoding: canonical, as: UTF8.self) == json["canonical"] as? String)
        #expect(canonical.map { String(format: "%02x", $0) }.joined() == json["canonical_utf8_hex"] as? String)
        var signed = set
        signed["signature"] = json["signature"]
        signed["key_id"] = json["key_id"]
        let keyID = try #require(json["key_id"] as? String)
        let publicKey = try #require(json["public_key"] as? String)
        let key = try #require(CampaignSigningKey(id: keyID, base64: publicKey))
        #expect(CampaignSignature.verify(try JSONSerialization.data(withJSONObject: signed), keys: [key]))
        signed["version"] = 13
        #expect(!CampaignSignature.verify(try JSONSerialization.data(withJSONObject: signed), keys: [key]))
    }

    @Test func numbersAsJavaScriptWritesThem() {
        let cases: [(Double, String)] = [(0.1, "0.1"), (-1.5, "-1.5"), (1e21, "1e+21"), (0.000001, "0.000001"), (1e-7, "1e-7"),
                                         (1.5e300, "1.5e+300"), (3, "3"), (0.5, "0.5")]
        for (value, text) in cases { #expect(CampaignSignature.javaScriptNumber(value) == text) }
    }
}
