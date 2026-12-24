import AppEnvironment
import AppGrowStackCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import PurchasesTesting
import RulesCore
import Testing

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var answers: [String: (Int, String)] = [:]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path())"
        let answer = lock.withLock { () -> (Int, String)? in
            requests.append(request)
            return answers[key]
        }
        guard let (status, body) = answer else { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private let installID = "A1B2C3D4-0000-4000-8000-000000000001"
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func stack(_ http: FakeHTTP) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: installID, assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.4.0", build: "140", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, meStore: MemoryAppGrowStackMeStore(), now: { start })
}

private let catalog = PurchaseCatalog(offerings: ["default": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual")]])

private let grantBody = #"{"active":true,"source":"grant","product_id":null,"state":"active","expires_at":1800604800000,"will_renew":null,"grant":{"kind":"platform","reason":"tester","until":1800604800000,"by":"owner"}}"#
private let storeBody = #"{"active":true,"source":"store","product_id":"app_premium_annual","state":"active","expires_at":1825920000000,"will_renew":true,"grant":null}"#

private func me(_ entitlement: String, groups: String = "power_free") -> String {
    #"{"unread":[],"segments":{"ids":["\#(groups)"],"computed_at":1},"price":{"tier":null,"experiment":null},"entitlement":\#(entitlement),"offer_windows":[]}"#
}

private func transaction(_ id: String, store: StoreName = .appStore) -> StoreTransaction {
    StoreTransaction(store: store, productID: "app_premium_annual", originalID: id, purchasedAt: start, environment: .sandbox, signed: "jws.\(id)")
}

struct PurchasesAppGrowStackTests {
    @Test func theEntitlementIsReadFromTheServerWithTheInstall() async throws {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let answer = try #require(await AppGrowStackEntitlementServer(stack: stack(http)).read())
        #expect(answer.active && answer.source == .grant && answer.grant?.reason == "tester" && answer.grant?.by == "owner")
        #expect(answer.expiresAt == Date(timeIntervalSince1970: 1_800_604_800))
        let request = http.requests[0]
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-Install") == installID.lowercased())
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.4.0/swift-appgrowstack/\(AppGrowStackSDK.version)")
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test func transactionsAreSentTwentyAtATimeToTheirStore() async throws {
        let http = FakeHTTP()
        http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        http.answers["POST /v1/entitlements/google/purchases"] = (200, storeBody)
        let server = AppGrowStackEntitlementServer(stack: stack(http))
        let many = (0..<25).map { transaction("t\($0)") } + [transaction("play", store: .playStore)]
        let answer = try #require(await server.send(many))
        #expect(answer.productID == "app_premium_annual" && answer.willRenew == true)
        #expect(http.requests.map { $0.url?.path() } == ["/v1/entitlements/transactions", "/v1/entitlements/transactions",
                                                         "/v1/entitlements/google/purchases"])
        let body = try JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as! [String: [String]]
        #expect(body["transactions"]?.count == 20)
        #expect(body["transactions"]?.first == "jws.t0")
        #expect(http.requests[0].value(forHTTPHeaderField: "Content-Type") == "application/json")
        let play = try JSONSerialization.jsonObject(with: http.requests[2].httpBody!) as! [String: [[String: String]]]
        #expect(play["purchases"] == [["purchase_token": "jws.play", "product_id": "app_premium_annual"]])
    }

    @Test func aRefusalOrABrokenAnswerIsNoAnswer() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (503, "{}")
        #expect(await AppGrowStackEntitlementServer(stack: stack(http)).read() == nil)
        http.answers["GET /v1/people/me"] = (200, me(#"{"active":"yes"}"#))
        #expect(await AppGrowStackEntitlementServer(stack: stack(http)).read() == nil)
    }

    @Test func theOfferSignatureIsAskedWithTheProductOfferAndToken() async throws {
        let http = FakeHTTP()
        http.answers["POST /v1/pricing/offer-signatures"] = (200, #"{"key_id":"K1","nonce":"0f1e2d3c-0000-4000-8000-000000000001","timestamp":1800000000000,"signature":"AQI="}"#)
        let token = try #require(stack(http).purchasingContext(catalog: { catalog }).appAccountToken)
        let signature = try await AppGrowStackOfferSigner(stack: stack(http)).signature(productID: "p", offerID: "o", appAccountToken: token)
        #expect(signature.keyID == "K1" && signature.timestamp == 1_800_000_000_000 && signature.signature == Data([1, 2]))
        let body = try JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as! [String: String]
        #expect(body == ["product_id": "p", "offer_id": "o", "app_account_token": installID.lowercased()])
    }

    @Test func theResolverUsesTheServerAndTheStackClock() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let resolver = stack(http).purchases(Purchasing { _ in FakePurchasing() }, store: UserDefaultsEntitlementStore(defaults: defaults),
                                             catalog: { catalog }).entitlements
        let answer = await resolver.refresh()
        #expect(answer.isPremium && answer.source == .grant && answer.grant?.kind == .platform && answer.checkedAt == start)
        let kept = UserDefaultsEntitlementStore(defaults: defaults)
        #expect(kept.cache?.readAt == start && kept.cache?.entitlement.source == .grant)
        http.answers["GET /v1/people/me"] = nil
        let again = stack(http).purchases(Purchasing { _ in FakePurchasing() }, store: kept, catalog: { catalog }).entitlements
        #expect(await again.refresh().source == .grant)
        #expect(http.requests.count == 1)
    }

    @Test func aReadMadeByAnotherCallerReachesTheResolverWithoutASecondRequest() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let s = stack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        await s.me.refresh()
        #expect(await resolver.refresh().source == .grant)
        #expect(resolver.cachedAt == start)
        #expect(http.requests.count == 1)
    }

    @Test func aStartedResolverPublishesAReadMadeByAnotherCaller() async {
        let http = FakeHTTP()
        let s = stack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        let updates = resolver.updates
        resolver.start(foregrounds: AsyncStream { $0.finish() })
        _ = await resolver.ready(timeout: .seconds(60))
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        await s.me.refresh(force: true)
        for await answer in updates {
            #expect(answer.isPremium && answer.source == .grant)
            break
        }
        resolver.stop()
    }

    @Test func anUnreadEntitlementKeepsThePreviousOne() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let s = stack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        await resolver.refresh()
        http.answers["GET /v1/people/me"] = (200, me("null", groups: "paid"))
        let answer = await resolver.refresh(force: true)
        #expect(answer.isPremium && answer.source == .grant)
        #expect(s.segments == ["paid"])
    }

    @Test func thePurchaseAnswerIsTheEntitlementAtOnceAndStaysAfterAnUnreadRead() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(#"{"active":false,"source":null,"product_id":null,"state":"none","expires_at":null,"will_renew":null,"grant":null}"#))
        http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        let s = stack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        #expect(await resolver.refresh().isPremium == false)
        #expect(await resolver.record([transaction("t1")]).isPremium)
        #expect(AppGrowStackEntitlementServer(stack: s).latest?.entitlement.productID == "app_premium_annual")
        #expect(await resolver.refresh().isPremium)
        #expect(http.requests.map(\.httpMethod) == ["GET", "POST"])
    }

    @Test func aForgottenEntitlementIsNotRestoredFromTheSavedAnswer() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let s = stack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        await resolver.refresh()
        await resolver.forget()
        http.answers["GET /v1/people/me"] = nil
        #expect(await resolver.refresh().isPremium == false)
        #expect(s.segments == ["power_free"])
    }

    @Test func unsentTransactionsAreKept() {
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let store = UserDefaultsEntitlementStore(defaults: defaults)
        store.unsent = [transaction("a")]
        store.sentKey = "k"
        #expect(UserDefaultsEntitlementStore(defaults: defaults).unsent == [transaction("a")])
        #expect(UserDefaultsEntitlementStore(defaults: defaults).sentKey == "k")
        store.unsent = []
        #expect(defaults.object(forKey: UserDefaultsEntitlementStore.unsentKey) == nil)
    }
}
