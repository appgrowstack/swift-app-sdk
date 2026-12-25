import CampaignCore
import CampaignTesting
import Foundation
import RulesCore
import Testing

struct BundledCampaignsTests {
    private let store = MemoryRemoteScreenBundleStore()

    private func source(_ data: Data?, keys: [SigningKey] = []) -> BundledCampaigns {
        BundledCampaigns(signingKeys: keys, screens: RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: store), read: { data })
    }

    @Test func theFileTheServerWritesGivesTheSignedSetAndItsScreens() async throws {
        let signing = try #require(JSONValue.parse(Data(contentsOf: casesDirectory.appending(path: "signing/set.json")))?.object)
        let key = SigningKey(id: try #require(signing["key_id"]?.string), publicKey: try #require(Data(base64Encoded: signing["public_key"]?.string ?? "")))
        let file = try Data(contentsOf: casesDirectory.appending(path: "paywall/bundle-file/ios.json"))
        let pages = try #require(JSONValue.parse(file)?.object?["bundles"]?.object).mapValues { Data(($0.string ?? "").utf8) }
        let source = source(file, keys: [key])
        guard case .bundled(let set, let etag) = try await source.fetch(etag: nil) else { return #expect(Bool(false)) }
        #expect(SetSignature.verify(set, keys: [key]))
        #expect(store.stored == pages)
        #expect(try await source.fetch(etag: etag) == .notModified)
    }

    @Test func aScreenThatDoesNotMatchItsHashIsLeftOut() async throws {
        let sha = String(repeating: "f", count: 64)
        _ = try await source(Data(#"{"set":{"version":1},"bundles":{"\#(sha)":"<html></html>"}}"#.utf8)).fetch(etag: nil)
        #expect(store.stored.isEmpty)
    }

    @Test func aFileThatCannotBeUsedSaysWhy() async {
        let key = SigningKey(id: "k1", publicKey: Data(repeating: 1, count: 32))
        await #expect(throws: BundledCampaigns.Unusable.missing) { try await source(nil).fetch(etag: nil) }
        await #expect(throws: BundledCampaigns.Unusable.malformed) { try await source(Data("{}".utf8)).fetch(etag: nil) }
        await #expect(throws: BundledCampaigns.Unusable.badSignature) {
            try await source(Data(#"{"set":{"version":1},"bundles":{}}"#.utf8), keys: [key]).fetch(etag: nil)
        }
    }
}
