import ConfigCore
import ConfigTesting
import CryptoKit
import Foundation
import RulesCore
import Testing

private let context = ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja",
                                    firstSeenAt: Date(timeIntervalSince1970: 0))
private let assignment = ConfigAssignment(id: "p1", source: .appTransaction)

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

struct ConfigSignatureTests {
    @Test func aFetchedSetThatDoesNotPassIsNeverSavedOrUsed() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let other = Curve25519.Signing.PrivateKey()
        let keys = [SigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let good = try signed(set(2, "good"), with: key)
        let storage = MemoryConfigStorage(set: good, etag: "\"v2\"")
        let forged = try signed(set(3, "forged"), with: other)
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource([.success(.fetched(forged, etag: "\"v3\""))], signingKeys: keys), storage: storage,
                               context: context, assignment: assignment, record: sink.record)
        #expect(config.session.setVersion == 2)
        #expect(await config.refresh() == false)
        #expect(storage.setData == good)
        #expect(sink.events == [.rejected(key: "_set", reason: .badSignature, setVersion: 3)])
    }

    @Test func aSavedSetThatNoLongerPassesFallsBackToTheBundledOne() {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [SigningKey(id: "k1", publicKey: key.publicKey.rawRepresentation)]
        let sink = RecordingConfigSink()
        let storage = MemoryConfigStorage(set: Data(set(5, "unsigned").utf8), etag: "\"v5\"")
        let config = RemoteConfigValues(source: FakeConfigSetSource(signingKeys: keys), storage: storage,
                               bundled: BundledConfigSetSource(data: Data(set(1, "bundled").utf8)), context: context,
                               assignment: assignment, record: sink.record)
        #expect(config.session.setVersion == 1)
        #expect(sink.events == [.rejected(key: "_set", reason: .badSignature, setVersion: 5)])
        #expect(storage.etag == nil)
    }

    @Test func theUnsignedSetShippedInTheAppIsNotSavedAndNotReported() async {
        let keys = [SigningKey(id: "k1", publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)]
        let sink = RecordingConfigSink()
        let storage = MemoryConfigStorage()
        let source = FakeConfigSetSource([.success(.bundled(Data(set(1, "bundled").utf8), etag: "\"bundled-1\""))], signingKeys: keys)
        let config = RemoteConfigValues(source: source, storage: storage, context: context, assignment: assignment, record: sink.record)
        #expect(await config.refresh() == false)
        #expect(storage.setData == nil)
        #expect(sink.events.isEmpty)
    }
}
