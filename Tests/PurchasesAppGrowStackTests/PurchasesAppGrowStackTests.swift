import AppEnvironment
import AppGrowStackCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import PurchasesTesting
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
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", installID: installID,
                 app: AppGrowStackApp(version: "3.4.0", build: "140", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, now: { start })
}

private let catalog = PurchaseCatalog(offerings: ["default": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual")]])

private let grantBody = #"{"active":true,"source":"grant","product_id":null,"state":"active","expires_at":1800604800000,"will_renew":null,"grant":{"kind":"platform","reason":"tester","until":1800604800000,"by":"owner"}}"#
private let storeBody = #"{"active":true,"source":"store","product_id":"app_premium_annual","state":"active","expires_at":1825920000000,"will_renew":true,"grant":null}"#

private func transaction(_ id: String, store: StoreName = .appStore) -> StoreTransaction {
    StoreTransaction(store: store, productID: "app_premium_annual", originalID: id, purchasedAt: start, environment: .sandbox, signed: "jws.\(id)")
}

struct PurchasesAppGrowStackTests {
    @Test func theEntitlementIsReadFromTheServerWithTheInstall() async throws {
        let http = FakeHTTP()
        http.answers["GET /v1/entitlements/me"] = (200, grantBody)
        let answer = try #require(await AppGrowStackEntitlementServer(stack: stack(http)).read())
        #expect(answer.active && answer.source == .grant && answer.grant?.reason == "tester" && answer.grant?.by == "owner")
        #expect(answer.expiresAt == Date(timeIntervalSince1970: 1_800_604_800))
        let request = http.requests[0]
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-Install") == installID.lowercased())
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.4.0/swift-app-purchases/\(PurchasesSDK.version)")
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
        http.answers["GET /v1/entitlements/me"] = (503, "{}")
        #expect(await AppGrowStackEntitlementServer(stack: stack(http)).read() == nil)
        http.answers["GET /v1/entitlements/me"] = (200, #"{"active":"yes"}"#)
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
        http.answers["GET /v1/entitlements/me"] = (200, grantBody)
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let resolver = stack(http).purchases(Purchasing { _ in FakePurchasing() }, store: UserDefaultsEntitlementStore(defaults: defaults),
                                             catalog: { catalog }).entitlements
        let answer = await resolver.refresh()
        #expect(answer.isPremium && answer.source == .grant && answer.grant?.kind == .platform && answer.checkedAt == start)
        let kept = UserDefaultsEntitlementStore(defaults: defaults)
        #expect(kept.cache?.readAt == start && kept.cache?.entitlement.source == .grant)
        http.answers["GET /v1/entitlements/me"] = nil
        let again = stack(http).purchases(Purchasing { _ in FakePurchasing() }, store: kept, catalog: { catalog }).entitlements
        #expect(await again.refresh().source == .grant)
        #expect(http.requests.count == 1)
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
