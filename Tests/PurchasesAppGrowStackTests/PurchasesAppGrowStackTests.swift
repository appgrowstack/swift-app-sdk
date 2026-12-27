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
    var results: (@Sendable (String) -> String)?
    var broken: (@Sendable (String) -> (any Error)?)?
    var refuses: (@Sendable (String) -> Bool)?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let text = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        if request.httpBody != nil, let error = broken?(text) {
            lock.withLock { requests.append(request) }
            throw error
        }
        if refuses?(text) == true {
            lock.withLock { requests.append(request) }
            return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!)
        }
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path())"
        let answer = lock.withLock { () -> (Int, String)? in
            requests.append(request)
            return answers[key].map { ($0.0, $0.0 == 200 && request.httpMethod == "POST" ? received($0.1, for: request) : $0.1) }
        }
        guard let (status, body) = answer else { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private extension FakeHTTP {
    func received(_ body: String, for request: URLRequest) -> String {
        let sent = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let ids = (sent["transactions"] as? [String]) ?? (sent["purchases"] as? [[String: String]])?.compactMap { $0["purchase_token"] }
        guard let ids else { return body }
        let each = ids.map { results?($0) ?? #"{"status":"accepted","reason":null}"# }.joined(separator: ",")
        return body.dropLast() + #","results":[\#(each)]}"#
    }
}

private let installID = "A1B2C3D4-0000-4000-8000-000000000001"
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func makeStack(_ http: FakeHTTP) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: installID, assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.4.0", build: "140", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, meStore: MemoryAppGrowStackMeStore(), now: { start })
}

private let catalog = PurchaseCatalog(offerings: ["default": [
    .init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual"),
    .init(id: "pass", plan: .pass, ios: "pass_30d", passLength: PurchasePeriod(unit: .day, value: 30)),
]])

private let grantBody = #"{"active":true,"source":"grant","product_id":null,"state":"active","expires_at":1800604800000,"will_renew":null,"grant":{"kind":"platform","reason":"tester","until":1800604800000,"by":"owner"}}"#
private let storeBody = #"{"active":true,"source":"store","product_id":"app_premium_annual","state":"active","expires_at":1825920000000,"will_renew":true,"grant":null}"#

private func me(_ entitlement: String, groups: String = "power_free") -> String {
    #"{"unread":[],"segments":{"ids":["\#(groups)"],"computed_at":1},"price":{"tier":null,"experiment":null},"entitlement":\#(entitlement),"offer_windows":[]}"#
}

private func transaction(_ id: String, product: String = "app_premium_annual", store: StoreName = .appStore) -> StoreTransaction {
    StoreTransaction(store: store, productID: product, originalID: id, purchasedAt: start, environment: .sandbox, signed: "jws.\(id)")
}

struct PurchasesAppGrowStackTests {
    @Test func theEntitlementIsReadFromTheServerWithTheInstall() async throws {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let answer = try #require(await AppGrowStackEntitlementServer(stack: makeStack(http)).read())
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
        let server = AppGrowStackEntitlementServer(stack: makeStack(http))
        let many = (0..<25).map { transaction("t\($0)") } + [transaction("play", store: .playStore)]
        let answer = try #require(await server.send(many, person: nil, refreshing: []).answer)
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
        #expect(await AppGrowStackEntitlementServer(stack: makeStack(http)).read() == nil)
        http.answers["GET /v1/people/me"] = (200, me(#"{"active":"yes"}"#))
        #expect(await AppGrowStackEntitlementServer(stack: makeStack(http)).read() == nil)
    }

    private func sent(_ http: FakeHTTP) -> [[String]] {
        http.requests.compactMap { $0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String]] }?["transactions"] }
    }

    private func recording(_ status: Int, _ ids: [String]) async -> (FakeHTTP, MemoryEntitlementStore, Entitlement) {
        let http = FakeHTTP()
        http.answers["POST /v1/entitlements/transactions"] = (status, storeBody)
        http.results = { id in
            switch id {
            case "jws.bad": #"{"status":"rejected","reason":"bad_signature"}"#
            case "jws.wait": #"{"status":"retry_later","reason":"store_unavailable"}"#
            case "jws.new": #"{"status":"not_known_yet","reason":null}"#
            default: #"{"status":"accepted","reason":null}"#
            }
        }
        let store = MemoryEntitlementStore()
        let resolver = makeStack(http).purchases(Purchasing { _ in FakePurchasing() }, store: store, catalog: { catalog }).entitlements
        return (http, store, await resolver.record(ids.map { transaction($0) }))
    }

    @Test func aRefusedPurchaseDoesNotHoldTheOthers() async {
        let (http, store, answer) = await recording(200, ["good", "bad", "wait", "new", "later"])
        #expect(answer.isPremium)
        #expect(store.record.unsent.map(\.originalID) == ["wait", "new"])
        #expect(sent(http) == [["jws.good", "jws.bad", "jws.wait", "jws.new", "jws.later"]])
    }

    @Test(arguments: [400, 401, 403, 404, 408, 429, 500, 503]) func aFailureThatPassesKeepsEveryPurchase(_ status: Int) async {
        let (http, store, _) = await recording(status, ["good", "bad"])
        #expect(store.record.unsent.map(\.originalID) == ["good", "bad"])
        #expect(sent(http).count == 1)
    }

    @Test func theOfferSignatureIsAskedWithTheProductOfferAndToken() async throws {
        let http = FakeHTTP()
        http.answers["POST /v1/pricing/offer-signatures"] = (200, #"{"key_id":"K1","nonce":"0f1e2d3c-0000-4000-8000-000000000001","timestamp":1800000000000,"signature":"AQI="}"#)
        let token = try #require(makeStack(http).purchasingContext(catalog: { catalog }).appAccountToken)
        let signature = try await AppGrowStackOfferSigner(stack: makeStack(http)).signature(productID: "p", offerID: "o", appAccountToken: token)
        #expect(signature.keyID == "K1" && signature.timestamp == 1_800_000_000_000 && signature.signature == Data([1, 2]))
        let body = try JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as! [String: String]
        #expect(body == ["product_id": "p", "offer_id": "o", "app_account_token": installID.lowercased()])
    }

    @Test func theResolverUsesTheServerAndTheStackClock() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let resolver = makeStack(http).purchases(Purchasing { _ in FakePurchasing() }, store: UserDefaultsEntitlementStore(defaults: defaults),
                                             catalog: { catalog }).entitlements
        let answer = await resolver.refresh()
        #expect(answer.isPremium && answer.source == .grant && answer.grant?.kind == .platform && answer.checkedAt == start)
        let kept = UserDefaultsEntitlementStore(defaults: defaults)
        #expect(kept.record.cache?.readAt == start && kept.record.cache?.entitlement.source == .grant)
        http.answers["GET /v1/people/me"] = nil
        let again = makeStack(http).purchases(Purchasing { _ in FakePurchasing() }, store: kept, catalog: { catalog }).entitlements
        #expect(await again.refresh().source == .grant)
        #expect(http.requests.count == 1)
    }

    @Test func aReadMadeByAnotherCallerReachesTheResolverWithoutASecondRequest() async {
        let http = FakeHTTP()
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        let s = makeStack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        await s.me.refresh()
        #expect(await resolver.refresh().source == .grant)
        #expect(resolver.cachedAt == start)
        #expect(http.requests.count == 1)
    }

    @Test func aStartedResolverPublishesAReadMadeByAnotherCaller() async {
        let http = FakeHTTP()
        let s = makeStack(http)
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
        let s = makeStack(http)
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
        let s = makeStack(http)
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
        let s = makeStack(http)
        let resolver = s.purchases(Purchasing { _ in FakePurchasing() }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        await resolver.refresh()
        await resolver.forget()
        http.answers["GET /v1/people/me"] = nil
        #expect(await resolver.refresh().isPremium == false)
        #expect(s.segments == ["power_free"])
    }

    @Test func whenThePersonOfTheStackChangesThePurchasesAreSentForTheNextOne() async {
        let http = FakeHTTP()
        http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        let s = makeStack(http)
        let purchasing = FakePurchasing()
        purchasing.transactions = [transaction("t1")]
        let entitlements = s.purchases(Purchasing { _ in purchasing }, store: MemoryEntitlementStore(), catalog: { catalog }).entitlements
        await entitlements.foreground()
        await entitlements.foreground()
        #expect(http.requests.map(\.httpMethod) == ["POST"])
        #expect(http.requests[0].value(forHTTPHeaderField: "AppGrowStack-Person") == nil)
        s.adopt(AppGrowStackIdentity(personID: "uid:next", merged: false))
        await entitlements.foreground()
        #expect(http.requests.map(\.httpMethod) == ["POST", "POST"])
        #expect(http.requests[1].value(forHTTPHeaderField: "AppGrowStack-Person") == "uid:next")
        s.forgetPerson()
        await entitlements.foreground()
        #expect(http.requests.count == 3)
        #expect(http.requests[2].value(forHTTPHeaderField: "AppGrowStack-Person") == "none")
    }

    private struct Shop {
        let http = FakeHTTP()
        let store = MemoryEntitlementStore()
        let purchasing = FakePurchasing()
        let stack: AppGrowStack
        let entitlements: EntitlementResolver

        init() {
            http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
            let (http, purchasing) = (http, purchasing)
            stack = makeStack(http)
            entitlements = stack.purchases(Purchasing { _ in purchasing }, store: store, catalog: { catalog }).entitlements
        }

        func adopt(_ person: String) { stack.adopt(AppGrowStackIdentity(personID: person, merged: false)) }

        func sent(for person: String) -> [String] {
            http.requests.filter { $0.value(forHTTPHeaderField: "AppGrowStack-Person") == person }.flatMap { request in
                (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String]] }?["transactions"] ?? []).sorted()
            }
        }
    }

    @Test func aPurchaseTakenWhileSignedOutIsSentAgainAtTheNextSignInOnly() async {
        let shop = Shop()
        shop.stack.forgetPerson()
        await shop.entitlements.record([transaction("pass", product: "pass_30d")])
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "none") == ["jws.pass"])
        shop.adopt("uid:a")
        await shop.entitlements.foreground()
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "uid:a") == ["jws.pass"])
        shop.adopt("uid:b")
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "uid:b") == [])
    }

    @Test func aPurchaseTakenBeforeTheFirstSignInIsSentAgainAfterARestart() async {
        let shop = Shop()
        await shop.entitlements.record([transaction("pass", product: "pass_30d")])
        shop.adopt("uid:a")
        let restarted = shop.stack.purchases(Purchasing { _ in FakePurchasing() }, store: shop.store, catalog: { catalog }).entitlements
        await restarted.refresh()
        #expect(shop.sent(for: "uid:a") == ["jws.pass"])
    }

    @Test func aPurchaseOfThePersonBeforeIsNotSentForAnother() async {
        let shop = Shop()
        shop.adopt("uid:a")
        await shop.entitlements.record([transaction("linked")])
        shop.http.answers["POST /v1/entitlements/transactions"] = (503, "")
        await shop.entitlements.record([transaction("waited")])
        shop.http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        shop.stack.forgetPerson()
        shop.purchasing.transactions = [transaction("linked")]
        await shop.entitlements.foreground()
        shop.purchasing.transactions = []
        await shop.entitlements.record([transaction("guest", product: "pass_30d")])
        shop.adopt("uid:b")
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "uid:b") == ["jws.guest"])
        shop.adopt("uid:a")
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "uid:a").filter { $0 == "jws.waited" }.count == 2)
        #expect(!shop.sent(for: "uid:a").contains("jws.guest"))
    }

    @Test func aPurchaseThatCouldNotBeSentStaysWithThePersonWhoBoughtIt() async {
        let shop = Shop()
        shop.adopt("uid:a")
        shop.http.answers["POST /v1/entitlements/transactions"] = (503, "")
        await shop.entitlements.record([transaction("waited")])
        shop.http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        shop.adopt("uid:b")
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "uid:b") == [])
        shop.adopt("uid:a")
        await shop.entitlements.foreground()
        #expect(shop.sent(for: "uid:a").count == 2)
        #expect(shop.store.record.unsent.isEmpty)
    }

    @Test func aRefusedBatchDoesNotStopTheBatchesAfterIt() async {
        let shop = Shop()
        shop.http.refuses = { $0.contains(#""jws.t0""#) }
        let answer = await shop.entitlements.record((0..<45).map { transaction("t\($0)") })
        #expect(answer.isPremium)
        #expect(sent(shop.http).map(\.count) == [20, 20, 5])
        #expect(shop.store.record.unsent.map(\.originalID) == (0..<20).map { "t\($0)" })
    }

    @Test func aBrokenConnectionStopsTheSendingAndKeepsEveryPurchase() async {
        let shop = Shop()
        shop.http.broken = { _ in URLError(.notConnectedToInternet) }
        await shop.entitlements.record((0..<45).map { transaction("t\($0)") })
        #expect(sent(shop.http).count == 1)
        #expect(shop.store.record.unsent.count == 45)
    }

    @Test func purchasesThatWaitAreNotDroppedPastFifty() async {
        let shop = Shop()
        shop.http.answers["POST /v1/entitlements/transactions"] = (503, "")
        for id in 0..<60 { await shop.entitlements.record([transaction("t\(id)")]) }
        #expect(shop.store.record.unsent.map(\.originalID) == (0..<60).map { "t\($0)" })
        shop.http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        await shop.entitlements.foreground()
        #expect(shop.store.record.unsent.isEmpty)
    }

    @Test func theRequestSaysThatResultsAreReadAndTheAnswerCarriesTheBasePlan() async throws {
        let http = FakeHTTP()
        http.answers["POST /v1/entitlements/transactions"] = (200, storeBody.replacingOccurrences(of: #""state""#, with: #""base_plan":"monthly","state""#))
        let answer = try #require(await AppGrowStackEntitlementServer(stack: makeStack(http)).send([transaction("t")], person: nil, refreshing: []).answer)
        #expect(http.requests[0].value(forHTTPHeaderField: "AppGrowStack-Purchase-Results") == "1")
        #expect(answer.basePlan == "monthly")
        http.answers["GET /v1/people/me"] = (200, me(grantBody))
        _ = await AppGrowStackEntitlementServer(stack: makeStack(http)).read()
        #expect(http.requests.last?.value(forHTTPHeaderField: "AppGrowStack-Purchase-Results") == nil)
    }

    @Test func theOwnersOfThePurchasesAreKept() async {
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let http = FakeHTTP()
        http.answers["POST /v1/entitlements/transactions"] = (200, storeBody)
        let resolver = makeStack(http).purchases(Purchasing { _ in FakePurchasing() }, store: UserDefaultsEntitlementStore(defaults: defaults), catalog: { catalog }).entitlements
        await resolver.record([transaction("pass")])
        #expect(UserDefaultsEntitlementStore(defaults: defaults).record.ownership.unlinked == [transaction("pass")])
    }

    @Test func theRecordIsKept() {
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let store = UserDefaultsEntitlementStore(defaults: defaults)
        store.record = EntitlementRecord(unsent: [transaction("a")], sentKey: "k")
        let other = UserDefaultsEntitlementStore(defaults: defaults)
        #expect(other.record == store.record)
        store.record = EntitlementRecord()
        #expect(other.record == EntitlementRecord())
    }

    @Test func thePurchasesOfTheVersionBeforeAreReadAndWrittenInOneRecord() throws {
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let unsent = #"[{"store":"app_store","productID":"p","originalID":"a","purchasedAt":0,"environment":"sandbox","signed":"jws.a"}]"#
        defaults.set(Data(unsent.utf8), forKey: "appgrowstack.entitlement.unsent")
        defaults.set("k", forKey: "appgrowstack.entitlement.sent")
        let store = UserDefaultsEntitlementStore(defaults: defaults)
        #expect(store.record.unsent.map(\.signed) == ["jws.a"] && store.record.sentKey == "k")
        var next = store.record
        next.sentKey = nil
        store.record = next
        #expect(UserDefaultsEntitlementStore(defaults: defaults).record == next)
        #expect(defaults.object(forKey: "appgrowstack.entitlement.unsent") == nil && defaults.object(forKey: "appgrowstack.entitlement.sent") == nil)
    }

    @Test func onePartThatCannotBeReadDoesNotLoseThePurchases() throws {
        let defaults = UserDefaults(suiteName: "purchases-\(UUID().uuidString)")!
        let record = EntitlementRecord(unsent: [transaction("a")])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json["cache"] = "later"
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: UserDefaultsEntitlementStore.recordKey)
        #expect(UserDefaultsEntitlementStore(defaults: defaults).record == record)
    }
}
