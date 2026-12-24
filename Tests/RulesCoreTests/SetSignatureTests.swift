import CryptoKit
import Foundation
import RulesCore
import Testing

private func signed(_ unsigned: String, with key: Curve25519.Signing.PrivateKey, keyID: String = "k1") throws -> Data {
    let json = try #require(JSONValue.parse(Data(unsigned.utf8)))
    let signature = try key.signature(for: SetSignature.canonical(json))
    var object = try #require(json.object)
    object["signature"] = .string(signature.base64EncodedString())
    object["key_id"] = .string(keyID)
    return JSONValue.object(object).data()
}

private func set(_ version: Int, _ headline: String) -> String {
    #"{"schema_version":1,"project":"p","version":\#(version),"published_at":0,"flags":{"h":{"type":"string","default":"\#(headline)","rules":[{"when":{"fact":"lang","eq":"ja"},"value":"日本 \"q\" \n 1.5"}]}},"weight":0.25}"#
}

struct SetSignatureTests {
    @Test func aSignedSetPassesAndAChangedOneDoesNot() throws {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [SigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let data = try signed(set(1, "a"), with: key)
        #expect(SetSignature.verify(data, keys: keys))
        let changed = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"a\"", with: "\"b\"").utf8)
        #expect(!SetSignature.verify(changed, keys: keys))
        #expect(SetSignature.verify(changed, keys: []))
        #expect(!SetSignature.verify(try signed(set(1, "a"), with: key, keyID: "k9"), keys: keys))
        #expect(!SetSignature.verify(Data(set(1, "a").utf8), keys: keys))
        let next = Curve25519.Signing.PrivateKey()
        let both = keys + [SigningKey(id: "k2", publicKey: next.publicKey.rawRepresentation)]
        #expect(SetSignature.verify(try signed(set(1, "a"), with: next, keyID: "k2"), keys: both))
        #expect(SigningKey(id: "k1", base64: key.publicKey.rawRepresentation.base64EncodedString()) == keys[0])
        #expect(SigningKey(id: "k1", base64: "AAAA") == nil)
    }

    @Test func canonicalJSONSortsKeysAndWritesNumbersAsJavaScriptDoes() {
        let json = JSONValue.object(["b": .int(1), "a": .array([.double(0.5), .double(3.0), .double(1e21), .double(1e-7)]), "c": .string("x\u{01}")])
        #expect(String(decoding: SetSignature.canonical(json), as: UTF8.self) == #"{"a":[0.5,3,1e+21,1e-7],"b":1,"c":"x\u0001"}"#)
    }
}

struct SigningCaseTests {
    @Test func theSharedSigningCase() throws {
        let url = casesDirectory.appending(path: "signing/set.json")
        let json = try #require(JSONValue.parse(try Data(contentsOf: url))?.object)
        let set = try #require(json["set"])
        let canonical = SetSignature.canonical(set)
        #expect(String(decoding: canonical, as: UTF8.self) == json["canonical"]?.string)
        #expect(canonical.map { String(format: "%02x", $0) }.joined() == json["canonical_utf8_hex"]?.string)
        var signed = try #require(set.object)
        signed["signature"] = json["signature"]
        signed["key_id"] = json["key_id"]
        let keyID = try #require(json["key_id"]?.string)
        let publicKey = try #require(json["public_key"]?.string)
        let key = try #require(SigningKey(id: keyID, base64: publicKey))
        #expect(SetSignature.verify(JSONValue.object(signed).data(), keys: [key]))
        signed["version"] = .int(13)
        #expect(!SetSignature.verify(JSONValue.object(signed).data(), keys: [key]))
    }

    @Test func numbersAsJavaScriptWritesThem() {
        let cases: [(Double, String)] = [(0.1, "0.1"), (-1.5, "-1.5"), (1e21, "1e+21"), (0.000001, "0.000001"), (1e-7, "1e-7"),
                                         (123456789012345683968, "123456789012345680000"), (1.5e300, "1.5e+300"), (3, "3"), (0.5, "0.5")]
        for (value, text) in cases { #expect(JSONValue.double(value).text == text) }
    }
}
