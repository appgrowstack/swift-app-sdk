import AppEnvironment
import AppGrowStackCore
import ConfigCore
import CryptoKit
import Foundation
import MediaAppGrowStack
import MediaCore
import RulesCore
import Testing

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var answers: [(Int, Data, [String: String])]

    init(_ answers: [(Int, Data, [String: String])]) { self.answers = answers }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let next = lock.withLock { () -> (Int, Data, [String: String]) in
            requests.append(request)
            return answers.isEmpty ? (500, Data(), [:]) : answers.removeFirst()
        }
        return (next.1, HTTPURLResponse(url: request.url!, statusCode: next.0, httpVersion: nil, headerFields: next.2)!)
    }
}

func stack(_ http: FakeHTTP, signingKeys: [SigningKey] = []) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: signingKeys, server: .staging, installID: "a1", assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "2.4.0", build: "240", environment: AppEnvironment(reason: .simulator), lang: "ja", region: "JP"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http)
}

let catalog = Data(#"{"schema_version":1,"project":"demo","version":2,"stage":"sandbox","base_url":"https://media.appgrowstack.com/demo/","media":{}}"#.utf8)

struct MediaAppGrowStackTests {
    @Test func fetchesTheCatalogWithTheETagTheEnvironmentAndTheCountry() async throws {
        let http = FakeHTTP([(200, catalog, ["ETag": "\"v2-sandbox\"", "AppGrowStack-Country": "jp"]), (304, Data(), ["AppGrowStack-Country": "XX"])])
        let source = stack(http).mediaSource()
        #expect(try await source.fetch(etag: nil) == .fetched(catalog, etag: "\"v2-sandbox\"", country: "JP"))
        #expect(try await source.fetch(etag: "\"v2-sandbox\"") == .notModified(country: nil))

        let first = http.requests[0]
        #expect(first.url?.absoluteString == "https://api-staging.appgrowstack.com/v1/media/catalogs/pk_KUdMabcdefghijklmnopqrst")
        #expect(first.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(first.value(forHTTPHeaderField: "AppGrowStack-Environment") == "sandbox/simulator")
        #expect(first.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/2.4.0/swift-app-media/\(MediaSDK.version)")
        #expect(http.requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"v2-sandbox\"")
    }

    @Test func aCatalogWithoutAValidSignatureIsRefused() async {
        let key = SigningKey(id: "k1", publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        let source = stack(FakeHTTP([(200, catalog, [:])]), signingKeys: [key]).mediaSource()
        await #expect(throws: MediaCatalogSignatureFailure.self) { try await source.fetch(etag: nil) }
    }

    @Test func otherStatusesThrow() async {
        let source = stack(FakeHTTP([(503, Data(), [:])])).mediaSource()
        await #expect(throws: MediaCatalogFetchFailure(status: 503)) { try await source.fetch(etag: nil) }
    }

    @Test func privateURLsSendTheUserTokenInChunksOfFifty() async throws {
        let shas = (0 ..< 51).map { String(format: "%064x", $0) }
        func answer(_ items: ArraySlice<String>, until: Int) -> Data {
            let urls = Dictionary(uniqueKeysWithValues: items.map { ($0, "https://api.appgrowstack.com/v1/media/private/pk/\($0)?until=1&sig=ab") })
            return try! JSONSerialization.data(withJSONObject: ["urls": urls, "until": until])
        }
        let http = FakeHTTP([(200, answer(shas[0 ..< 50], until: 1_800_000_900_000), [:]), (200, answer(shas[50...], until: 1_800_000_800_000), [:])])
        let grant = try await stack(http).mediaPrivateURLs(userToken: { "ut_1" }).urls(for: shas)
        #expect(grant.urls.count == 51)
        #expect(grant.until == Date(timeIntervalSince1970: 1_800_000_800))
        #expect(http.requests.count == 2)
        let first = http.requests[0]
        #expect(first.httpMethod == "POST")
        #expect(first.url?.path() == "/v1/media/private-urls")
        #expect(first.value(forHTTPHeaderField: "AppGrowStack-User") == "ut_1")
        #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer pk_KUdMabcdefghijklmnopqrst")
        let sent = try #require(try JSONSerialization.jsonObject(with: first.httpBody ?? Data()) as? [String: [String]])
        #expect(sent["items"]?.count == 50)
    }

    @Test func privateURLsWithoutATokenOrEntitlementAreRefused() async {
        let noToken = stack(FakeHTTP([])).mediaPrivateURLs(userToken: { nil })
        await #expect(throws: MediaPrivateURLError.notEntitled) { try await noToken.urls(for: ["a"]) }
        let refused = stack(FakeHTTP([(403, Data(#"{"error":"media_not_entitled"}"#.utf8), [:])])).mediaPrivateURLs(userToken: { "ut_1" })
        await #expect(throws: MediaPrivateURLError.notEntitled) { try await refused.urls(for: ["a"]) }
    }

    @Test func startMediaInstallsTheLibraryAndDownloadsWithoutTheKey() async throws {
        let file = Data("hero".utf8)
        let sha = MediaHash.sha256(file)
        let body = Data(#"{"schema_version":1,"project":"demo","version":5,"stage":"production","base_url":"https://media.appgrowstack.com/demo/","media":{"home.hero":{"kind":"image","access":"public","prefetch":true,"variants":[{"files":[{"sha256":"\#(sha)","type":"image/webp","bytes":4,"width":686}]}]}}}"#.utf8)
        let http = FakeHTTP([(200, body, ["ETag": "\"v5-production\""]), (200, file, [:])])
        let directory = FileManager.default.temporaryDirectory.appending(path: "media-connector-\(UUID().uuidString)")
        let media = stack(http).startMedia(storage: MemoryMediaCatalogStorage(), files: MediaFileStore(directory: directory), record: { _ in })
        #expect(MediaLibrary.current === media)
        #expect(await media.refresh())
        #expect(http.requests.count == 2)
        let download = http.requests[1]
        #expect(download.url?.absoluteString == "https://media.appgrowstack.com/demo/\(sha).webp")
        #expect(download.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(media.cachedFile("home.hero")?.lastPathComponent == "\(sha).webp")
    }
}
