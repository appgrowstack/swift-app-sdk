import AppEnvironment
import AppGrowStackCore
import CampaignAppGrowStack
import CampaignCore
import CampaignTesting
import Foundation
import RulesCore
import Testing

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var answers: [Result<(Int, String, [String: String]), Error>]

    init(_ answers: [Result<(Int, String, [String: String]), Error>]) { self.answers = answers }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let next = lock.withLock { () -> Result<(Int, String, [String: String]), Error> in
            requests.append(request)
            return answers.isEmpty ? .success((500, "", [:])) : answers.removeFirst()
        }
        let (status, body, headers) = try next.get()
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}

struct Offline: Error {}

private var clientPattern: Regex<(Substring, Substring, Substring?, Substring?)> { #/^(ios|android)\/\d+\.\d+(\.\d+)?\/[a-z][a-z0-9-]{1,40}\/\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/# }

func stack(_ http: FakeHTTP) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], server: .production, installID: "a1", assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, meStore: MemoryAppGrowStackMeStore())
}

let bundled = BundledCampaignSetFetcher(data: Data(#"{"version":1,"campaigns":[]}"#.utf8))

struct CampaignAppGrowStackTests {
    @Test func fetchesTheSetWithTheETagAndTheClientHeader() async throws {
        let http = FakeHTTP([.success((200, #"{"version":4}"#, ["ETag": "\"v4\""])), .success((304, "", [:]))])
        let source = stack(http).campaignSource()
        #expect(try await source.fetch(etag: nil) == .fetched(Data(#"{"version":4}"#.utf8), etag: "\"v4\""))
        #expect(try await source.fetch(etag: "\"v4\"") == .notModified)

        let first = http.requests[0]
        #expect(first.httpMethod == "GET")
        #expect(first.url?.absoluteString == "https://api.appgrowstack.com/v1/campaigns/sets/pk_KUdMabcdefghijklmnopqrst")
        #expect(first.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(first.value(forHTTPHeaderField: "AppGrowStack-Device") == AppGrowStack.deviceHash(publicKey: "pk_KUdMabcdefghijklmnopqrst", deviceID: "abc"))
        #expect(first.value(forHTTPHeaderField: "AppGrowStack-Install") == "a1")
        #expect(first.value(forHTTPHeaderField: "If-None-Match") == nil)
        let client = try #require(first.value(forHTTPHeaderField: "AppGrowStack-Client"))
        #expect(client == "ios/3.3.0/swift-app-campaign/\(CampaignSDK.version)")
        #expect(client.wholeMatch(of: clientPattern) != nil)
        #expect(http.requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"v4\"")
    }

    @Test func theSourceCarriesTheKeysOfTheStack() {
        let stack = stack(FakeHTTP([]))
        #expect(stack.campaignSource().signingKeys == [SigningKey(id: "k1", publicKey: Data(count: 32))])
        #expect(stack.campaignSource(fallback: bundled).signingKeys == stack.signingKeys)
    }

    @Test func contextCarriesTheBuildAndTheEarlierFirstSeenDate() {
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let storage = MemoryAppGrowStackStorage(firstSeenAt: Date(timeIntervalSince1970: 1_760_000_000))
        let stack = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "a1", assignment: { nil }, storefront: { nil }, firstSeenAt: earlier,
                                 app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .testFlight), lang: "ja", region: "JP"),
                                 storage: storage, deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: FakeHTTP([]))
        let context = stack.campaignContext
        #expect(context == CampaignContext(platform: "ios", appVersion: "3.3.0", build: "330", channel: "testflight",
                                           lang: "ja", region: "JP", firstSeenAt: earlier))
    }

    @Test func otherStatusesThrow() async {
        let source = stack(FakeHTTP([.success((503, "", [:]))])).campaignSource()
        await #expect(throws: CampaignSetFetchFailure(status: 503)) { try await source.fetch(etag: "\"v4\"") }
    }

    @Test func theBundledFileIsTheSetAndItsScreensUntilTheFirstFetch() async throws {
        let page = Data("<html>p</html>".utf8)
        let sha = RemoteScreenBundles.sha256(page)
        let file = Data(#"{"set":{"campaigns":[],"version":1},"bundles":{"\#(sha)":"<html>p</html>"}}"#.utf8)
        let store = MemoryRemoteScreenBundleStore()
        let stack = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [], server: .staging, installID: "a1", assignment: { nil }, storefront: { nil },
                                 app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"),
                                 http: FakeHTTP([.failure(Offline())]))
        let source = stack.campaignSource(fallback: stack.bundledCampaignSource({ file }, store: store))
        guard case .bundled(let set, let etag) = try await source.fetch(etag: nil) else { return #expect(Bool(false)) }
        #expect(JSONValue.parse(set) == JSONValue.parse(Data(#"{"campaigns":[],"version":1}"#.utf8)))
        #expect(etag != nil)
        #expect(store.stored == [sha: page])
    }

    @Test func theBundledFileIsFoundInAFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "bundled-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Growth", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: "appgrowstack-campaigns.json"))
        let bundle = try #require(Bundle(url: root))
        #expect(AppGrowStack.bundledCampaigns(bundle, subdirectory: "Growth")() == Data("{}".utf8))
        #expect(AppGrowStack.bundledCampaigns(bundle)() == nil)
    }

    @Test func theBundledSetIsUsedOnlyUntilTheFirstFetch() async throws {
        let offline = stack(FakeHTTP([.failure(Offline()), .failure(Offline())])).campaignSource(fallback: bundled)
        #expect(try await offline.fetch(etag: nil) == .bundled(Data(#"{"version":1,"campaigns":[]}"#.utf8), etag: bundled.etag))
        await #expect(throws: Offline.self) { try await offline.fetch(etag: "\"v4\"") }
        await #expect(throws: Offline.self) { try await stack(FakeHTTP([.failure(Offline())])).campaignSource().fetch(etag: nil) }
    }
}
