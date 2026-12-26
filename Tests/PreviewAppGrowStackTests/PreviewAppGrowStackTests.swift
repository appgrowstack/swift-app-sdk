import AppEnvironment
import AppGrowStackCore
import CampaignCore
import CampaignTesting
import Foundation
import PreviewAppGrowStack
import PreviewCore
import SurfaceCore
import Testing

final class FakePreviewHTTP: AppGrowStackHTTP, @unchecked Sendable {
    typealias Answer = (status: Int, body: Data, headers: [String: String])
    private let lock = NSLock()
    private var handler: (URLRequest) -> Answer
    private(set) var requests: [URLRequest] = []

    init(_ handler: @escaping (URLRequest) -> Answer) { self.handler = handler }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = lock.withLock {
            requests.append(request)
            return handler(request)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!
        return (answer.body, response)
    }

    var sent: [URLRequest] { lock.withLock { requests } }
}

private let pairURL = URL(string: "https://preview.appgrowstack.com/pair/\(String(repeating: "a", count: 32))")!
private let token = "pv_\(String(repeating: "T", count: 40))"
private let patternHTML = Data("<html><style data-ags-theme>:root{}</style><body><script>run()</script></body></html>".utf8)
private let patternSHA = RemoteScreenBundles.sha256(patternHTML)
private let catalogJSON = Data("""
{"org":"org_self000000000000","projects":[],"patterns":[{"pattern":"paywall_plan_cards","kind":"paywall","title":"プラン","sha256":"\(patternSHA)","bytes":\(patternHTML.count),"script_sha256":"\(String(repeating: "A", count: 43))=","examples":[{"id":"progress","fixture":{"description":"d","langs":["ja"],"region":"JP","facts":{"reward_name":"靴"},"products":[{"package_id":"$rc_annual","product_id":"example.pro.annual","price":"¥6,000","period":"year","has_intro_offer":false}],"manifest":{"features":[],"reviews":[],"deadline_facts":[]}}}]}]}
""".utf8)

private func server(_ request: URLRequest) -> FakePreviewHTTP.Answer {
    let path = request.url!.path()
    if request.value(forHTTPHeaderField: "AppGrowStack-Environment")?.hasPrefix("production") == true { return (403, Data(), [:]) }
    switch (request.httpMethod, path) {
    case ("POST", "/v1/preview/devices"):
        return (201, Data(#"{"token":"\#(token)","org":"org_self000000000000","expires_at":1}"#.utf8), [:])
    case ("GET", "/v1/preview/catalog"):
        if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" { return (304, Data(), ["ETag": "\"v1\""]) }
        return (200, catalogJSON, ["ETag": "\"v1\""])
    case ("GET", "/v1/preview/patterns/\(patternSHA)"):
        return (200, patternHTML, [:])
    default:
        return (404, Data(), [:])
    }
}

private func stack(_ http: FakePreviewHTTP, environment: AppEnvironment = AppEnvironment(reason: .testFlight), sessions: any PreviewSessionStore = MemoryPreviewSessionStore()) -> PreviewAppGrowStack {
    PreviewAppGrowStack(environment: environment, deviceName: "iPhone", deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "device-1"), sessions: sessions, http: http)
}

struct PreviewLinkTests {
    @Test func readsTheTokenOnlyFromThePreviewHost() {
        #expect(PreviewLink.pairToken(in: pairURL) == String(repeating: "a", count: 32))
        #expect(PreviewLink.pairToken(in: URL(string: "https://example.com/pair/\(String(repeating: "a", count: 32))")!) == nil)
        #expect(PreviewLink.pairToken(in: URL(string: "http://preview.appgrowstack.com/pair/\(String(repeating: "a", count: 32))")!) == nil)
        #expect(PreviewLink.pairToken(in: URL(string: "https://preview.appgrowstack.com/pair/short")!) == nil)
    }

    @Test func theDeviceHashIsSaltedForPreview() {
        #expect(PreviewAppGrowStack.deviceHash(deviceID: "device-1") == "05bdad9684796eca9ad64c43f191e992f118c4e1a43fd9bb04a5c37f2c1cb882")
    }
}

struct PreviewAppGrowStackTests {
    @Test func pairsThenReadsTheCatalogAndThePattern() async throws {
        let http = FakePreviewHTTP(server)
        let preview = stack(http)
        let session = try await preview.pair(url: pairURL)
        #expect(session.token == token)
        let pair = try #require(http.sent.first)
        let body = try JSONDecoder().decode([String: String].self, from: try #require(pair.httpBody))
        #expect(body == ["pair_token": String(repeating: "a", count: 32), "name": "iPhone", "platform": "ios"])
        #expect(pair.value(forHTTPHeaderField: "AppGrowStack-Device") == PreviewAppGrowStack.deviceHash(deviceID: "device-1"))
        #expect(pair.value(forHTTPHeaderField: "AppGrowStack-Environment") == "sandbox/testflight")
        #expect(pair.value(forHTTPHeaderField: "Authorization") == nil)

        let catalog = try await preview.catalog()
        #expect(catalog.patterns.map(\.pattern) == ["paywall_plan_cards"])
        #expect(http.sent.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        let again = try await preview.catalog()
        #expect(again == catalog)
        #expect(http.sent.last?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")

        let html = try await preview.pattern(catalog.patterns[0])
        #expect(html == patternHTML)
        #expect(String(data: preview.themed(html, css: ":root{--a:#000}"), encoding: .utf8)?.contains("<style data-ags-theme>:root{--a:#000}</style>") == true)

        let spec = try #require(PreviewScreenMapping.spec(catalog.patterns[0]))
        let fixture = try #require(PreviewScreenMapping.fixture(catalog.patterns[0].examples[0].fixture))
        let setup = PreviewScreenMapping.setup(spec, fixture: fixture, lang: "ja")
        #expect(setup.plan.screen == "paywall_plan_cards" && setup.plan.sha256 == patternSHA && setup.facts == ["reward_name": .string("靴")])
    }

    @Test func dropsAPatternWhoseShaDiffers() async throws {
        let http = FakePreviewHTTP { request in
            request.url!.path().hasPrefix("/v1/preview/patterns/") ? (200, Data("<html>other</html>".utf8), [:]) : server(request)
        }
        let preview = stack(http, sessions: MemoryPreviewSessionStore(PreviewSession(token: token, org: "org_self000000000000", expiresAt: 1)))
        let catalog = try await preview.catalog()
        await #expect(throws: PreviewFailure.mismatch) { try await preview.pattern(catalog.patterns[0]) }
    }

    @Test func aProductionBuildNeitherPairsNorReads() async throws {
        let http = FakePreviewHTTP(server)
        let preview = stack(http, environment: AppEnvironment(reason: .appStore),
                            sessions: MemoryPreviewSessionStore(PreviewSession(token: token, org: "org_self000000000000", expiresAt: 1)))
        await #expect(throws: PreviewFailure.production) { try await preview.pair(url: pairURL) }
        await #expect(throws: PreviewFailure.production) { try await preview.catalog() }
        await #expect(throws: PreviewFailure.production) { try await preview.bundleFetcher(publicKey: "key").fetch(sha256: patternSHA) }
        #expect(http.sent.isEmpty)
    }

    @Test func aRefusedLinkOrTokenIsReported() async throws {
        let http = FakePreviewHTTP { _ in (401, Data(), [:]) }
        let sessions = MemoryPreviewSessionStore()
        let preview = stack(http, sessions: sessions)
        await #expect(throws: PreviewFailure.refused(status: 401)) { try await preview.pair(url: pairURL) }
        await #expect(throws: PreviewFailure.notPaired) { try await preview.catalog() }
        sessions.save(PreviewSession(token: token, org: "org_self000000000000", expiresAt: 1))
        await #expect(throws: PreviewFailure.refused(status: 401)) { try await preview.catalog() }
        #expect(preview.session == nil)
    }

    @Test func bundlesAreReadWithoutTheTokenAndChecked() async throws {
        let bundle = Data("<html>a</html>".utf8)
        let sha = RemoteScreenBundles.sha256(bundle)
        let http = FakePreviewHTTP { request in
            request.url!.path() == "/v1/screens/bundles/key/\(sha)" && request.value(forHTTPHeaderField: "Authorization") == nil ? (200, bundle, [:]) : (404, Data(), [:])
        }
        let preview = stack(http, sessions: MemoryPreviewSessionStore(PreviewSession(token: token, org: "org_self000000000000", expiresAt: 1)))
        let bundles = preview.bundles(publicKey: "key", store: MemoryRemoteScreenBundleStore())
        let spec = RemoteScreenSpec(id: "paywall_a", sha256: sha, kind: .paywall)
        #expect(await bundles.prefetch([spec]) == [sha])
    }

    @MainActor @Test func aPatternOpensFromItsExampleAndReachesReady() async throws {
        let http = FakePreviewHTTP(server)
        let preview = stack(http, sessions: MemoryPreviewSessionStore(PreviewSession(token: token, org: "org_self000000000000", expiresAt: 1)))
        let pattern = try await preview.catalog().patterns[0]
        let html = try await preview.pattern(pattern)
        let spec = try #require(PreviewScreenMapping.spec(pattern))
        let fixture = try #require(PreviewScreenMapping.fixture(pattern.examples[0].fixture))
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([pattern.sha256: html]))
        let opener = RemoteScreenOpener(bundles: bundles, purchasing: RemoteScreenFixturePurchasing(fixture: fixture), lang: "ja", region: fixture.region,
                                        clock: ManualRemoteScreenClock(), record: PreviewAppGrowStack.discard)
        let run = try #require(await opener.open(RemoteScreenRequest(screen: spec, placement: RemoteScreenFixtureSetup.placement, facts: fixture.facts)) { _, _, _ in
            FakeRemoteScreenSurface(.ready(height: nil))
        })
        #expect(run.phase == .shown)
    }
}

struct PreviewScreenOpeningTests {
    private static let bundle = Data("<html><body><script>run()</script></body></html>".utf8)
    private static let bundleSHA = RemoteScreenBundles.sha256(bundle)

    private static func project() throws -> PreviewProject {
        let json = """
        {"project":"gamification-app","name":"ごほうび習慣","public_key":"key","stages":{},"params":{},"experiments":[],"notices":[],
         "screens":[{"screen":"home_card_v1","stages":["sandbox"],"bundle":{"kind":"card","min_host":{"ios":"0.1.0"},"fallback":"paywall_a","facts":["remaining_count"],"sha256":"\(bundleSHA)","bytes":\(bundle.count),"script_sha256":"\(String(repeating: "A", count: 43))="},
                     "fixture":{"langs":["ja","en"],"region":"JP","facts":{"remaining_count":3,"reward_name":"靴"},"products":[]}}]}
        """
        return try JSONDecoder().decode(PreviewProject.self, from: Data(json.utf8))
    }

    private static func preview(_ http: FakePreviewHTTP) -> PreviewAppGrowStack {
        PreviewAppGrowStack(environment: AppEnvironment(reason: .testFlight), deviceName: "iPhone", deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "device-1"),
                            sessions: MemoryPreviewSessionStore(PreviewSession(token: token, org: "org_self000000000000", expiresAt: 1)), http: http)
    }

    @MainActor private static func opened(_ opening: PreviewScreenOpening) async throws -> RemoteScreenRun {
        let opener = RemoteScreenOpener(bundles: opening.bundles, purchasing: opening.purchasing, lang: opening.lang, region: opening.fixture.region,
                                        clock: ManualRemoteScreenClock(), record: PreviewAppGrowStack.discard)
        return try #require(await opener.open(opening.request) { _, _, _ in FakeRemoteScreenSurface(.ready(height: nil)) })
    }

    @MainActor @Test func aScreenOpensWithTheSameSetupAsTheFixtureTable() async throws {
        let http = FakePreviewHTTP { request in
            request.url!.path() == "/v1/screens/bundles/key/\(Self.bundleSHA)" ? (200, Self.bundle, [:]) : (404, Data(), [:])
        }
        let project = try Self.project()
        let opening = try await Self.preview(http).opening(project.screens[0], in: project, lang: "fr")
        #expect(opening.lang == "ja")
        #expect(opening.request.inlineHeight == RemoteScreenFixtureSetup.inlineHeight)
        #expect(opening.request.screen.fallback == .skip)
        let run = try await Self.opened(opening)
        let expected = opening.setup
        #expect(run.setup.plan == expected.plan)
        #expect(run.setup.context == expected.context)
        #expect(run.setup.products == expected.products && run.setup.region == "JP" && run.setup.lang == "ja")
    }

    @Test func aScreenWhoseBundleDiffersDoesNotOpen() async throws {
        let http = FakePreviewHTTP { _ in (200, Data("<html>other</html>".utf8), [:]) }
        let project = try Self.project()
        await #expect(throws: PreviewFailure.mismatch) { try await Self.preview(http).opening(project.screens[0], in: project, lang: "ja") }
    }

    @MainActor @Test func aPatternOpensWithTheProjectTheme() async throws {
        let preview = Self.preview(FakePreviewHTTP(server))
        let pattern = try await preview.catalog().patterns[0]
        let opening = try await preview.opening(pattern, example: pattern.examples[0], css: ":root{--a:#111}", lang: "en")
        #expect(opening.lang == "ja")
        #expect(opening.request.screen.sha256 != pattern.sha256)
        #expect(opening.request.screen.scriptSHA256 == pattern.scriptSHA256)
        guard case .ready(let html) = await opening.bundles.stored(sha256: opening.request.screen.sha256) else { Issue.record("not stored"); return }
        #expect(String(data: html, encoding: .utf8)?.contains("<style data-ags-theme>:root{--a:#111}</style>") == true)
        let run = try await Self.opened(opening)
        #expect(run.setup.context == opening.setup.context)
        #expect(run.setup.products.map(\.packageID) == ["$rc_annual"])
    }
}
