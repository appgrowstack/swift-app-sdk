import AppEnvironment
import AppGrowStackCore
import AppLinks
import CampaignAppGrowStack
import CampaignCore
import ConfigAppGrowStack
import Foundation
import LinksAppGrowStack
import MediaAppGrowStack
import NoticesAppGrowStack
import NotificationsAppGrowStack
import PreviewAppGrowStack
import PreviewCore
import PurchasesAppGrowStack
import PurchasesCore
import RulesCore
@testable import SessionsAppGrowStack
import SessionsCore
import SupportAppGrowStack
import SupportCore
import Testing

struct Endpoint: Decodable, Sendable {
    let name: String
    let method: String
    let path: String
    let headers: [String]

    func accepts(_ path: String) -> Bool {
        let expected = self.path.split(separator: "/", omittingEmptySubsequences: false)
        let actual = path.split(separator: "/", omittingEmptySubsequences: false)
        return expected.count == actual.count && zip(expected, actual).allSatisfy { $0.hasPrefix(":") ? !$1.isEmpty : $0 == $1 }
    }
}

enum EndpointTable {
    private struct File: Decodable { let endpoints: [Endpoint] }

    static func read() throws -> [String: Endpoint] {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases/connector/endpoints.json")
        let endpoints = try JSONDecoder().decode(File.self, from: Data(contentsOf: file)).endpoints
        return Dictionary(uniqueKeysWithValues: endpoints.map { ($0.name, $0) })
    }
}

final class RecordingHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { sent } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { sent.append(request) }
        throw URLError(.notConnectedToInternet)
    }
}

private let key = "pk_KUdMabcdefghijklmnopqrst"
private let digest = String(repeating: "a", count: 64)
private let ticket = "tkt_0123456789abcdef"
private let session = "ses_abcdefghijklmnopqrst"
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let environment = AppEnvironment(reason: .testFlight)

private func transaction(_ store: StoreName) -> StoreTransaction {
    StoreTransaction(store: store, productID: "p", originalID: "1", purchasedAt: start, environment: .sandbox, signed: "signed")
}

private let device = SessionDevice(
    sessionID: session, startedAt: 1_795_230_000_000,
    info: SessionDeviceInfo(appVersion: "3.4.0", build: "340", environment: environment, lang: "ja", region: "JP", timeZone: "Asia/Tokyo",
                            osVersion: "26.1", deviceModel: "iPhone17,1", screen: SessionDevice.Screen(w: 402, h: 874, scale: 3)),
    installID: "i1")

private let diagnostic = SessionDiagnostic(
    id: "dgn_abcdefghijklmnopqrst", kind: .hang, installID: "i1", appVersion: "3.4.0", build: "340", osVersion: "26.1",
    deviceModel: "iPhone17,1", appBinary: "App", periodFrom: 1_795_230_000_000, periodTo: 1_795_230_060_000, durationMs: 5200,
    sessionID: session, hangT: 400, stack: Data(#"{"callStacks":[]}"#.utf8))

private let supportContext = SupportContext(appVersion: "3.4.0", build: "340", osVersion: "26.1", deviceModel: "iPhone17,1",
                                            environment: environment, isPremium: false, sessionID: session, screen: "settings")

private let pattern = PreviewPattern(pattern: "p", kind: "paywall", title: "P", sha256: digest, bytes: 1, scriptSHA256: digest, examples: [])

struct ConnectorCall: Sendable, CustomTestStringConvertible {
    let endpoint: String
    let testDescription: String
    let run: @Sendable (AppGrowStack, RecordingHTTP) async -> Void

    init(_ endpoint: String, _ note: String? = nil, run: @escaping @Sendable (AppGrowStack, RecordingHTTP) async -> Void) {
        self.endpoint = endpoint
        testDescription = note.map { "\(endpoint) (\($0))" } ?? endpoint
        self.run = run
    }
}

private func support(_ stack: AppGrowStack) -> AppGrowStackSupportTransport {
    stack.supportTransport(uid: { "u1" }, tokens: MemorySupportTokenStore(token: String(repeating: "t", count: 43)))
}

private func preview(_ http: RecordingHTTP) -> PreviewAppGrowStack {
    PreviewAppGrowStack(environment: environment, deviceName: "iPhone", server: .staging, deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"),
                        sessions: MemoryPreviewSessionStore(PreviewSession(token: "pv_" + String(repeating: "a", count: 40), org: "o", expiresAt: 1)),
                        http: http)
}

private let calls: [ConnectorCall] = [
    ConnectorCall("getCampaignSet") { stack, _ in _ = try? await stack.campaignSource().fetch(etag: nil) },
    ConnectorCall("getConfigSet") { stack, _ in _ = try? await stack.configSource().fetch(etag: nil) },
    ConnectorCall("getScreenBundle") { stack, _ in _ = try? await AppGrowStackScreenBundleFetcher(stack: stack).fetch(sha256: digest) },
    ConnectorCall("getScreenBundle", "preview") { _, http in _ = try? await preview(http).bundleFetcher(publicKey: key).fetch(sha256: digest) },
    ConnectorCall("recordAttribution") { stack, _ in
        _ = await stack.attributionResolver().resolve(AttributionRequest(installID: "i1", appVersion: "3.4.0", firstOpenAt: 1))
    },
    ConnectorCall("createTicket") { stack, _ in
        _ = try? await support(stack).submit(SupportRequest(category: .billing, subject: "", body: "b", email: "", images: []),
                                             context: supportContext, lang: "ja")
    },
    ConnectorCall("listTickets") { stack, _ in _ = try? await support(stack).tickets() },
    ConnectorCall("postTicketMessage") { stack, _ in _ = try? await support(stack).reply("b", to: ticket) },
    ConnectorCall("uploadAttachment") { stack, _ in
        _ = try? await support(stack).uploadImage(SupportImage(data: Data([1]), contentType: "image/jpeg"), ticketID: ticket)
    },
    ConnectorCall("createFeedback") { stack, _ in _ = try? await support(stack).sendFeedback("t", context: supportContext, lang: "ja") },
    ConnectorCall("listArticles") { stack, _ in _ = try? await support(stack).articles(lang: "ja") },
    ConnectorCall("notifyOpened") { stack, _ in try? await stack.notificationOpenReporter().report(sendID: "snd_1") },
    ConnectorCall("getMe") { stack, _ in _ = await stack.me.refresh(force: true) },
    ConnectorCall("getMe", "owner claim") { stack, _ in
        _ = await stack.claimOwner(URL(string: "https://example.com/app/owner-claim/\(String(repeating: "a", count: 32))")!)
    },
    ConnectorCall("createOfferSignature") { stack, _ in
        _ = try? await AppGrowStackOfferSigner(stack: stack).signature(productID: "p", offerID: "o", appAccountToken: nil)
    },
    ConnectorCall("postEntitlementTransactions") { stack, _ in _ = await AppGrowStackEntitlementServer(stack: stack).send([transaction(.appStore)], person: stack.adoptedPerson, refreshing: []) },
    ConnectorCall("recordGooglePurchases") { stack, _ in _ = await AppGrowStackEntitlementServer(stack: stack).send([transaction(.playStore)], person: stack.adoptedPerson, refreshing: []) },
    ConnectorCall("findMergedPeople") { stack, _ in
        stack.adopt(AppGrowStackIdentity(personID: "uid:a", merged: false))
        _ = await AppGrowStackEntitlementServer(stack: stack).mergedPeople(from: ["uid:b"])
    },
    ConnectorCall("getMe", "entitlement") { stack, _ in _ = await AppGrowStackEntitlementServer(stack: stack).read() },
    ConnectorCall("startOfferWindow") { stack, _ in _ = await AppGrowStackOfferWindowServer(stack: stack).start("year_one", startedAt: start) },
    ConnectorCall("getMe", "offer windows") { stack, _ in _ = await AppGrowStackOfferWindowServer(stack: stack).list() },
    ConnectorCall("useOfferWindow") { stack, _ in
        _ = await AppGrowStackOfferWindowServer(stack: stack).use("year_one", purchase: OfferWindowPurchase(store: .appStore, productID: "p"),
                                                                  purchasedAt: start)
    },
    ConnectorCall("clearOfferWindows") { stack, _ in _ = await AppGrowStackOfferWindowServer(stack: stack).clear() },
    ConnectorCall("postSessionBatch") { stack, _ in _ = try? await stack.sessionSink().send(SessionBatch(session: device, seq: 0, events: [])) },
    ConnectorCall("putSessionSegment") { stack, _ in
        _ = try? await stack.sessionReplaySink().upload(SessionReplayUpload(sessionID: session, seq: 3, token: "t", body: Data([1])))
    },
    ConnectorCall("postSessionDiagnostic") { stack, _ in _ = try? await stack.sessionDiagnosticSink().send(diagnostic) },
    ConnectorCall("sessionLive") { stack, http in
        let offer = SessionLiveOffer(token: "t", url: URL(string: "wss://api-staging.appgrowstack.com/v1/sessions/live")!)
        _ = try? await http.send(stack.sessionLiveConnector().request(for: offer))
    },
    ConnectorCall("getNoticeFeed") { stack, _ in _ = try? await stack.noticeSource().feed() },
    ConnectorCall("readNotices") { stack, _ in _ = try? await stack.noticeSource().markRead(["n1"]) },
    ConnectorCall("getMediaCatalog") { stack, _ in _ = try? await stack.mediaSource().fetch(etag: nil) },
    ConnectorCall("createMediaPrivateUrls") { stack, _ in _ = try? await stack.mediaPrivateURLs(userToken: { "user" }).urls(for: [digest]) },
    ConnectorCall("createAiSurface") { stack, _ in
        let fetcher = AppGrowStackScreenSurfaceFetcher(stack: stack, userToken: { "user" })
        _ = try? await fetcher.compose(ScreenSurfaceAsk(sha256: digest, task: "week_review", lang: "ja", facts: [:]), userToken: "user")
    },
    ConnectorCall("createAiFeedback") { stack, _ in
        try? await AppGrowStackScreenSurfaceFetcher(stack: stack, userToken: { "user" }).reportBad(call: "aic_A1b2C3d4E5f6G7h8I9j0", userToken: "user")
    },
    ConnectorCall("pairPreviewDevice") { _, http in
        _ = try? await preview(http).pair(url: URL(string: "https://preview.appgrowstack.com/pair/\(String(repeating: "a", count: 32))")!)
    },
    ConnectorCall("getPreviewCatalog") { _, http in _ = try? await preview(http).catalog() },
    ConnectorCall("getPreviewPattern") { _, http in _ = try? await preview(http).pattern(pattern) },
]

private let endpointsTheSDKDoesNotCall: Set<String> = [
    "postEvents", "getNoticeImage", "getMediaPrivateFile", "createAiCall",
    "getMySegments", "getMyEntitlement", "listOfferWindows",
]

struct ConnectorEndpointTests {
    @Test(arguments: calls)
    func theRequestMatchesTheContract(_ call: ConnectorCall) async throws {
        let endpoint = try #require(try EndpointTable.read()[call.endpoint])
        let http = RecordingHTTP()
        let stack = AppGrowStack(publicKey: key, signingKeys: [], server: .staging, installID: "a1b2c3d4-0000-4000-8000-000000000001", assignment: { nil }, storefront: { nil },
                                 app: AppGrowStackApp(version: "3.4.0", build: "340", environment: environment, lang: "ja", region: "JP"),
                                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http,
                                 meStore: MemoryAppGrowStackMeStore())
        await call.run(stack, http)
        let request = try #require(http.requests.first)
        let path = try #require(request.url?.path())
        #expect(http.requests.count == 1)
        #expect(request.httpMethod == endpoint.method)
        #expect(endpoint.accepts(path), "\(path) is not \(endpoint.path)")
        let missing = endpoint.headers.filter { (request.value(forHTTPHeaderField: $0) ?? "").isEmpty }
        #expect(missing.isEmpty)
    }

    @Test func everyEndpointIsCalledOrListedAsNotCalled() throws {
        let called = Set(calls.map(\.endpoint))
        #expect(called.isDisjoint(with: endpointsTheSDKDoesNotCall))
        #expect(try Set(EndpointTable.read().keys) == called.union(endpointsTheSDKDoesNotCall))
    }
}
