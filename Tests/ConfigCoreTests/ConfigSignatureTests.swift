import ConfigCore
import ConfigTesting
import CryptoKit
import Foundation
import Testing

private let context = ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja",
                                    firstSeenAt: Date(timeIntervalSince1970: 0))
private let assignment = ConfigAssignment(id: "p1", source: .appTransaction)

private func signed(_ unsigned: String, with key: Curve25519.Signing.PrivateKey, keyID: String = "k1") throws -> Data {
    let json = try #require(ConfigJSON.parse(Data(unsigned.utf8)))
    let signature = try key.signature(for: ConfigSignature.canonical(json))
    var object = try #require(json.object)
    object["signature"] = .string(signature.base64EncodedString())
    object["key_id"] = .string(keyID)
    return ConfigJSON.object(object).data()
}

private func set(_ version: Int, _ headline: String) -> String {
    #"{"schema_version":1,"project":"p","version":\#(version),"published_at":0,"flags":{"h":{"type":"string","default":"\#(headline)","rules":[{"when":{"fact":"lang","eq":"ja"},"value":"日本 \"q\" \n 1.5"}]}},"weight":0.25}"#
}

struct ConfigSignatureTests {
    @Test func aSignedSetPassesAndAChangedOneDoesNot() throws {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [ConfigSigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let data = try signed(set(1, "a"), with: key)
        #expect(ConfigSignature.verify(data, keys: keys))
        let changed = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"a\"", with: "\"b\"").utf8)
        #expect(!ConfigSignature.verify(changed, keys: keys))
        #expect(ConfigSignature.verify(changed, keys: []))
        #expect(!ConfigSignature.verify(try signed(set(1, "a"), with: key, keyID: "k9"), keys: keys))
        #expect(!ConfigSignature.verify(Data(set(1, "a").utf8), keys: keys))
        let next = Curve25519.Signing.PrivateKey()
        let both = keys + [ConfigSigningKey(id: "k2", publicKey: next.publicKey.rawRepresentation)]
        #expect(ConfigSignature.verify(try signed(set(1, "a"), with: next, keyID: "k2"), keys: both))
        #expect(ConfigSigningKey(id: "k1", base64: key.publicKey.rawRepresentation.base64EncodedString()) == keys[0])
        #expect(ConfigSigningKey(id: "k1", base64: "AAAA") == nil)
    }

    @Test func canonicalJSONSortsKeysAndWritesNumbersAsJavaScriptDoes() {
        let json = ConfigJSON.object(["b": .int(1), "a": .array([.double(0.5), .double(3.0), .double(1e21), .double(1e-7)]), "c": .string("x\u{01}")])
        #expect(String(decoding: ConfigSignature.canonical(json), as: UTF8.self) == #"{"a":[0.5,3,1e+21,1e-7],"b":1,"c":"x\u0001"}"#)
    }

    @Test func aFetchedSetThatDoesNotPassIsNeverSavedOrUsed() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let other = Curve25519.Signing.PrivateKey()
        let keys = [ConfigSigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let good = try signed(set(2, "good"), with: key)
        let storage = MemoryConfigStorage(set: good, etag: "\"v2\"")
        let forged = try signed(set(3, "forged"), with: other)
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource([.success(.fetched(forged, etag: "\"v3\""))]), storage: storage,
                               context: context, assignment: assignment, publicKeys: keys, record: sink.record)
        #expect(config.session.setVersion == 2)
        #expect(await config.refresh() == false)
        #expect(storage.setData == good)
        #expect(sink.events == [.rejected(key: "_set", reason: .badSignature, setVersion: 3)])
    }

    @Test func aSavedSetThatNoLongerPassesFallsBackToTheBundledOne() {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [ConfigSigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: Data(set(5, "unsigned").utf8)),
                               bundled: BundledConfigSetSource(data: Data(set(1, "bundled").utf8)), context: context,
                               assignment: assignment, publicKeys: keys, record: sink.record)
        #expect(config.session.setVersion == 1)
        #expect(sink.events == [.rejected(key: "_set", reason: .badSignature, setVersion: 5)])
    }
}

struct ConfigSignatureCaseTests {
    @Test func theSharedSigningCase() throws {
        let url = casesDirectory.appending(path: "signing/set.json")
        let json = try #require(ConfigJSON.parse(try Data(contentsOf: url))?.object)
        let set = try #require(json["set"])
        let canonical = ConfigSignature.canonical(set)
        #expect(String(decoding: canonical, as: UTF8.self) == json["canonical"]?.string)
        #expect(canonical.map { String(format: "%02x", $0) }.joined() == json["canonical_utf8_hex"]?.string)
        var signed = try #require(set.object)
        signed["signature"] = json["signature"]
        signed["key_id"] = json["key_id"]
        let keyID = try #require(json["key_id"]?.string)
        let publicKey = try #require(json["public_key"]?.string)
        let key = try #require(ConfigSigningKey(id: keyID, base64: publicKey))
        #expect(ConfigSignature.verify(ConfigJSON.object(signed).data(), keys: [key]))
        signed["version"] = .int(13)
        #expect(!ConfigSignature.verify(ConfigJSON.object(signed).data(), keys: [key]))
    }

    @Test func numbersAsJavaScriptWritesThem() {
        let cases: [(Double, String)] = [(0.1, "0.1"), (-1.5, "-1.5"), (1e21, "1e+21"), (0.000001, "0.000001"), (1e-7, "1e-7"),
                                         (123456789012345680000, "123456789012345680000"), (1.5e300, "1.5e+300"), (3, "3"), (0.5, "0.5")]
        for (value, text) in cases { #expect(ConfigSignature.javaScriptNumber(value) == text) }
    }
}
