import AppEnvironment
import AppGrowStackCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import PurchasesTesting
import RulesCore
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let minute: TimeInterval = 60
private let day: TimeInterval = 86_400

private final class Backend: AppGrowStackHTTP, @unchecked Sendable {
    struct Sent: Equatable {
        let person: String?
        let ids: [String]
    }

    struct Asked: Hashable {
        let into: String
        let from: [String]
    }

    struct Post: Hashable {
        let ids: [String]
        let refresh: String?
    }

    private let lock = NSLock()
    private var log: [Sent] = []
    private var posts: [Post] = []
    private var questions: [Asked] = []
    var merges: Set<String> = []
    var mergesStatus = 200
    private var readCount = 0
    private var time = start
    private var held: [CheckedContinuation<Void, Never>] = []
    var isHeld = false
    var isOnline = true
    var postStatus = 200
    var read = Backend.none
    var judge: @Sendable (String) -> String = { _ in #"{"status":"accepted","reason":null}"# }
    var answer: @Sendable ([String]) -> String = { _ in Backend.none }

    static let none = #"{"active":false,"source":null,"product_id":null,"state":"none","expires_at":null,"will_renew":null,"grant":null}"#
    static let grant = #"{"active":true,"source":"grant","product_id":null,"state":"active","expires_at":1800604800000,"will_renew":null,"grant":{"kind":"platform","reason":"tester","until":1800604800000,"by":"owner"}}"#

    static func active(_ product: String, days: Double = 30, state: String = "active", renews: Bool = true) -> String {
        let end = Int((start.timeIntervalSince1970 + days * day) * 1000)
        return #"{"active":\#(state == "active"),"source":"store","product_id":"\#(product)","state":"\#(state)","expires_at":\#(end),"will_renew":\#(renews),"grant":null}"#
    }

    func takePosts() -> [Post] {
        lock.withLock {
            defer { posts = [] }
            return posts
        }
    }

    var sent: [Sent] { lock.withLock { log } }
    var asked: [Asked] { lock.withLock { questions } }
    var reads: Int { lock.withLock { readCount } }
    var now: Date {
        get { lock.withLock { time } }
        set { lock.withLock { time = newValue } }
    }

    func release() {
        let waiting = lock.withLock {
            defer { held = [] }
            isHeld = false
            return held
        }
        waiting.forEach { $0.resume() }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await withCheckedContinuation { continuation in
            let passes = lock.withLock {
                if isHeld { held.append(continuation) }
                return !isHeld
            }
            if passes { continuation.resume() }
        }
        if request.url?.path() == "/v1/people/me/merges" { return try merged(request) }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String]] }
        let ids = body?["transactions"]?.map { String($0.dropFirst(4)) }
        lock.withLock {
            if let ids {
                log.append(Sent(person: request.value(forHTTPHeaderField: "AppGrowStack-Person"), ids: ids.sorted()))
                posts.append(Post(ids: ids.sorted(), refresh: request.value(forHTTPHeaderField: "AppGrowStack-Purchase-Refresh")))
            } else { readCount += 1 }
        }
        guard isOnline else { throw URLError(.notConnectedToInternet) }
        guard let ids else { return reply(request, 200, #"{"unread":[],"segments":{"ids":[],"computed_at":1},"price":{"tier":null,"experiment":null},"entitlement":\#(read),"offer_windows":[]}"#) }
        return reply(request, postStatus, answer(ids).dropLast() + #","results":[\#(ids.map(judge).joined(separator: ","))]}"#)
    }

    private func merged(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        guard let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any],
              let into = body["person_id"] as? String, let from = body["from"] as? [String] else { throw URLError(.badURL) }
        lock.withLock { questions.append(Asked(into: into, from: from)) }
        guard isOnline else { throw URLError(.notConnectedToInternet) }
        return reply(request, mergesStatus, #"{"merged_from":[\#(from.filter(merges.contains).map { "\"\($0)\"" }.joined(separator: ","))]}"#)
    }

    private func reply(_ request: URLRequest, _ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private let catalog = PurchaseCatalog(offerings: ["default": [
    .init(id: "$rc_annual", plan: .annual, ios: "annual"),
    .init(id: "pass", plan: .pass, ios: "pass_30d", passLength: PurchasePeriod(unit: .day, value: 30)),
]])

private func bought(_ id: String, _ product: String = "annual", expires: Date? = nil) -> StoreTransaction {
    StoreTransaction(store: .appStore, productID: product, originalID: id, purchasedAt: start, expiresAt: product == "pass_30d" ? nil : expires ?? start + 30 * day,
                     environment: .sandbox, signed: "jws.\(id)")
}

private func renewed(_ id: String, month: Double) -> StoreTransaction {
    StoreTransaction(store: .appStore, productID: "annual", originalID: id, purchasedAt: start + month * 30 * day, expiresAt: start + (month + 1) * 30 * day,
                     environment: .sandbox, signed: "jws.\(id)")
}

private final class Rejections: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var products: [String] { lock.withLock { stored } }

    func add(_ event: PurchasesEvent) {
        guard event.name == "purchase_rejected", case .string(let product)? = event.props["product_id"] else { return }
        lock.withLock { stored.append(product) }
    }
}

private final class HaltingStore: EntitlementStore, @unchecked Sendable {
    private let saved: MemoryEntitlementStore
    private let live: MemoryEntitlementStore
    private let lock = NSLock()
    private var writesLeft: Int

    init(_ saved: MemoryEntitlementStore, writes: Int) {
        self.saved = saved
        writesLeft = writes
        live = MemoryEntitlementStore(saved.record)
    }

    var record: EntitlementRecord {
        get { live.record }
        set {
            live.record = newValue
            let isSaved = lock.withLock {
                writesLeft -= 1
                return writesLeft >= 0
            }
            if isSaved { saved.record = newValue }
        }
    }
}

private struct Device {
    let rejections = Rejections()
    let backend: Backend
    let purchasing: FakePurchasing
    let store: MemoryEntitlementStore
    let storage: MemoryAppGrowStackStorage
    let stack: AppGrowStack
    let entitlements: EntitlementResolver

    init(cache: EntitlementCache? = nil, previous: Device? = nil, version: String = "3.4.0", writes: Int? = nil) {
        let (backend, purchasing) = (previous?.backend ?? Backend(), previous?.purchasing ?? FakePurchasing())
        (self.backend, self.purchasing) = (backend, purchasing)
        let kept = previous?.store ?? MemoryEntitlementStore(EntitlementRecord(cache: cache))
        let resolving: any EntitlementStore = if let writes { HaltingStore(kept, writes: writes) } else { kept }
        store = kept
        storage = previous?.storage ?? MemoryAppGrowStackStorage()
        stack = AppGrowStack(
            publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "A1B2C3D4-0000-4000-8000-000000000001",
            assignment: { nil }, storefront: { nil }, app: AppGrowStackApp(version: version, build: "140", environment: AppEnvironment(reason: .appStore), lang: "ja"),
            storage: storage, deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: backend, meStore: MemoryAppGrowStackMeStore(),
            now: { backend.now })
        entitlements = stack.purchases(Purchasing { _ in purchasing }, store: resolving, catalog: { catalog }, track: rejections.add).entitlements
    }

    func signIn(_ person: String?, mergedFrom: String? = nil) {
        if let person { stack.adopt(AppGrowStackIdentity(personID: person, merged: mergedFrom != nil, mergedFrom: mergedFrom)) } else { stack.forgetPerson() }
    }

    func pass(_ time: TimeInterval) { backend.now += time }

    func sent(for person: String) -> [String] { backend.sent.filter { $0.person == person }.flatMap(\.ids) }
}

struct RetiredPurchaseTests {
    @Test(arguments: [nil, "uid:a"]) func aProductThatIsNoLongerSoldStaysPremiumAfterTheAnswerIsOld(_ person: String?) async {
        let device = Device()
        device.signIn(person)
        device.purchasing.transactions = [bought("1", "retired")]
        device.backend.answer = { $0.contains("1") ? Backend.active("retired") : Backend.none }
        #expect(await device.entitlements.foreground().isPremium)
        for _ in 0..<3 {
            device.pass(16 * minute)
            #expect(await device.entitlements.foreground().isPremium)
        }
        #expect(device.backend.sent.map(\.ids) == Array(repeating: ["1"], count: 4))
        #expect(await device.entitlements.refresh(force: true).isPremium)
        #expect(await device.entitlements.record([bought("2", "coins")]).isPremium)
    }

    @Test func aReadThatDoesNotSeeThePurchasesDoesNotEndThem() async {
        let device = Device()
        device.signIn(nil)
        device.purchasing.transactions = [bought("1", "retired")]
        device.backend.answer = { _ in Backend.active("retired") }
        await device.entitlements.foreground()
        device.pass(minute)
        await device.stack.me.refresh(force: true)
        #expect(await device.entitlements.refresh().isPremium)
        device.backend.postStatus = 503
        device.pass(16 * minute)
        #expect(await device.entitlements.refresh().isPremium)
        device.backend.postStatus = 200
        device.backend.answer = { _ in Backend.active("retired", state: "revoked") }
        device.purchasing.transactions = [bought("1", "retired")]
        #expect(await device.entitlements.refresh().isPremium == false)
    }

    @Test func aGrantIsReadWhenThePurchasesCannotBeSent() async {
        let device = Device()
        device.signIn(nil)
        device.purchasing.transactions = [bought("1", "retired")]
        device.backend.postStatus = 503
        device.backend.read = Backend.grant
        #expect(await device.entitlements.foreground().source == .grant)
    }

    @Test func aPassTheStoreNoLongerReturnsStaysPremiumWhileSignedOut() async {
        let device = Device()
        device.signIn(nil)
        device.backend.answer = { $0.contains("pass") ? Backend.active("pass_30d") : Backend.none }
        #expect(await device.entitlements.record([bought("pass", "pass_30d")]).isPremium)
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium)
    }

    @Test func theStrongestAnswerOfTheRequestsIsUsedWhenOnlyTheSentPurchasesCount() async {
        let device = Device()
        device.signIn(nil)
        device.backend.answer = { $0.contains("t0") ? Backend.active("retired") : Backend.none }
        device.purchasing.transactions = (0..<25).map { bought("t\($0)", "retired") }
        #expect(await device.entitlements.foreground().isPremium)
    }
}

struct RefreshTests {
    private let package = PurchasePackage(id: "$rc_annual", offering: "default", productID: "annual", plan: .annual, price: "¥6,000")

    @Test(arguments: [nil, "uid:a"]) func openingTheAppNeverMovesAPurchase(_ person: String?) async {
        let device = Device()
        device.signIn(person)
        device.purchasing.transactions = [bought("1")]
        device.backend.answer = { _ in Backend.active("annual") }
        #expect(await device.entitlements.foreground().isPremium)
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
        device.pass(16 * minute)
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
        await device.entitlements.refresh(force: true)
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
        device.purchasing.transactions = [bought("1"), bought("2", "coins")]
        await device.entitlements.record([bought("2", "coins")])
        device.pass(16 * minute)
        await device.entitlements.foreground()
        #expect(Set(device.backend.takePosts().map(\.refresh)) == ["1"])
    }

    @Test func openingAnAppWithoutSignInNeverMovesAPurchase() async {
        let device = Device()
        device.purchasing.transactions = [bought("1")]
        await device.entitlements.foreground()
        device.pass(16 * minute)
        await device.entitlements.foreground()
        await device.entitlements.record([bought("2")])
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1"), .init(ids: ["2"], refresh: "1")])
    }

    @Test(arguments: [nil, "uid:a", "no sign-in"]) func aPurchaseAndARestoreMoveOnlyWhatWasAskedFor(_ person: String?) async {
        let device = Device()
        if person != "no sign-in" { device.signIn(person) }
        device.purchasing.transactions = [bought("1")]
        await device.entitlements.foreground()
        _ = device.backend.takePosts()
        device.purchasing.purchaseOutcome = .purchased(bought("2"))
        _ = await device.entitlements.purchase(package)
        #expect(device.backend.takePosts().filter { $0.refresh == nil } == [.init(ids: ["2"], refresh: nil)])
        device.purchasing.restoreOutcome = .restored([bought("1")])
        _ = await device.entitlements.restore()
        #expect(device.backend.takePosts().filter { $0.refresh == nil } == [.init(ids: ["1"], refresh: nil)])
        device.pass(16 * minute)
        device.purchasing.transactions = [bought("1"), bought("3")]
        await device.entitlements.foreground()
        #expect(Set(device.backend.takePosts().map(\.refresh)) == ["1"])
    }

    @Test(arguments: [nil, "uid:a", "no sign-in"]) func aRestoreThatDidNotArriveIsStillARestoreAfterALaunch(_ person: String?) async {
        let device = Device()
        if person != "no sign-in" { device.signIn(person) }
        device.purchasing.transactions = [bought("1")]
        await device.entitlements.foreground()
        device.purchasing.restoreOutcome = .restored([bought("1")])
        device.backend.isOnline = false
        _ = await device.entitlements.restore()
        await device.entitlements.foreground()
        device.backend.isOnline = true
        let launched = Device(previous: device)
        _ = launched.backend.takePosts()
        await launched.entitlements.foreground()
        #expect(launched.backend.takePosts() == [.init(ids: ["1"], refresh: nil)])
        launched.pass(16 * minute)
        launched.purchasing.transactions = [bought("1"), bought("2")]
        await launched.entitlements.foreground()
        #expect(Set(launched.backend.takePosts().map(\.refresh)) == ["1"])
    }

    @Test(arguments: [nil, "uid:a"]) func aSignInDoesNotMoveAPurchase(_ before: String?) async {
        let device = Device()
        device.signIn(before)
        device.purchasing.transactions = [bought("1")]
        await device.entitlements.foreground()
        _ = device.backend.takePosts()
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
    }

    @Test func aRestoreThatDidNotArriveWaitsForThePersonWhoAsked() async {
        let device = Device()
        device.signIn("uid:a")
        device.purchasing.transactions = [bought("1")]
        device.purchasing.restoreOutcome = .restored([bought("1")])
        device.backend.isOnline = false
        _ = await device.entitlements.restore()
        device.backend.isOnline = true
        _ = device.backend.takePosts()
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
        device.signIn("uid:a")
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: nil)])
    }

    @Test func aRestoreThatDidNotArriveFollowsAMerge() async {
        let device = Device()
        device.signIn("uid:a")
        device.purchasing.restoreOutcome = .restored([bought("1")])
        device.backend.isOnline = false
        _ = await device.entitlements.restore()
        device.backend.isOnline = true
        device.backend.merges = ["uid:a"]
        _ = device.backend.takePosts()
        device.signIn("uid:b", mergedFrom: "uid:a")
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: nil)])
    }

    @Test func aPostponedRestoreKeepsAskingAndTheRestIsARefresh() async {
        let device = Device()
        device.signIn("uid:a")
        device.purchasing.transactions = [bought("1"), bought("wait")]
        device.backend.judge = { $0 == "wait" ? #"{"status":"retry_later","reason":"payment_pending"}"# : #"{"status":"accepted","reason":null}"# }
        device.purchasing.restoreOutcome = .restored([bought("wait")])
        _ = await device.entitlements.restore()
        await device.entitlements.foreground()
        _ = device.backend.takePosts()
        device.pass(16 * minute)
        await device.entitlements.foreground()
        #expect(Set(device.backend.takePosts()) == [.init(ids: ["wait"], refresh: nil), .init(ids: ["1"], refresh: "1")])
        #expect(device.store.record.unsent.map(\.originalID) == ["wait"])
    }

    @Test func aRenewalThatWasRestoredIsAskedOnlyOnce() async {
        let device = Device()
        device.signIn("uid:a")
        device.purchasing.restoreOutcome = .restored([renewed("1", month: 1)])
        _ = await device.entitlements.restore()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: nil)])
        device.purchasing.transactions = [renewed("1", month: 2)]
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
    }

    @Test func aProductThatIsNoLongerSoldStaysPremiumOnTheSecondDeviceOfAnAppWithoutSignIn() async {
        let device = Device()
        device.purchasing.transactions = [bought("1", "retired")]
        device.backend.answer = { $0.contains("1") ? Backend.active("retired") : Backend.none }
        #expect(await device.entitlements.foreground().isPremium)
        device.pass(minute)
        await device.stack.me.refresh(force: true)
        #expect(await device.entitlements.refresh().isPremium)
        for _ in 0..<2 {
            device.pass(16 * minute)
            #expect(await device.entitlements.foreground().isPremium)
        }
        #expect(Set(device.backend.takePosts()) == [.init(ids: ["1"], refresh: "1")])
    }

    @Test func aRestoreWhileNobodyIsSignedInIsNotARestoreOfTheNextPerson() async {
        let device = Device()
        device.signIn(nil)
        device.purchasing.transactions = [bought("1")]
        device.purchasing.restoreOutcome = .restored([bought("1")])
        device.backend.isOnline = false
        _ = await device.entitlements.restore()
        device.backend.isOnline = true
        _ = device.backend.takePosts()
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.backend.takePosts() == [.init(ids: ["1"], refresh: "1")])
    }

    @Test func aRestoreThatTheStorePutsOffKeepsAProductThatIsNoLongerSold() async {
        let device = Device()
        device.purchasing.transactions = [bought("1", "retired")]
        device.backend.answer = { _ in Backend.active("retired") }
        #expect(await device.entitlements.foreground().isPremium)
        device.backend.answer = { _ in Backend.none }
        device.backend.judge = { _ in #"{"status":"retry_later","reason":"store_unavailable"}"# }
        device.purchasing.restoreOutcome = .restored([bought("1", "retired")])
        _ = await device.entitlements.restore()
        #expect(device.entitlements.current.isPremium)
        #expect(await device.entitlements.refresh().isPremium)
    }

    @Test func theStrongestAnswerOfSeveralRequestsIsUsedWithoutSignIn() async {
        let device = Device()
        device.purchasing.transactions = [bought("01", "retired")] + (2...25).map { bought($0 < 10 ? "0\($0)" : "\($0)", "coins") }
        device.backend.answer = { $0.contains("01") ? Backend.active("retired") : Backend.none }
        #expect(await device.entitlements.foreground().isPremium)
    }

    @Test func aRefusedRestoreIsNoLongerARestore() async {
        let device = Device()
        device.signIn("uid:a")
        device.backend.judge = { _ in #"{"status":"rejected","reason":"bad_signature"}"# }
        device.purchasing.restoreOutcome = .restored([bought("1")])
        _ = await device.entitlements.restore()
        #expect(device.store.record.ownership.asked.isEmpty)
    }

    @Test func thePurchasesKeptByAnOlderVersionAreRead() throws {
        let kept = #"{"person":"uid:a","unlinked":[],"linked":["app_store:annual:1"],"waiting":{},"accountIDs":{},"taken":["app_store:annual:1"],"rejected":{}}"#
        let ownership = try JSONDecoder().decode(PurchaseOwnership.self, from: Data(kept.utf8))
        #expect(ownership.person == "uid:a")
        #expect(ownership.linked == ["app_store:annual:1"])
    }
}

struct InterruptedSaveTests {
    private static let writes = 0..<16
    private let pass = bought("pass", "pass_30d")

    private func unsent(for person: String?) async -> Device {
        let device = Device()
        device.signIn(person)
        device.backend.isOnline = false
        await device.entitlements.record([pass])
        device.backend.isOnline = true
        return device
    }

    private func delivered(_ device: Device, to person: String) async -> Bool {
        let before = device.sent(for: person).count
        let launched = Device(previous: device, version: "9.9.9")
        launched.signIn(person)
        await launched.entitlements.foreground()
        return device.sent(for: person).count > before
    }

    @Test(arguments: writes) func anUnsentPassStaysWithItsBuyerWhenThePersonChanges(_ writes: Int) async {
        let device = await unsent(for: "uid:a")
        let stopped = Device(previous: device, writes: writes)
        stopped.signIn("uid:b")
        await stopped.entitlements.foreground()
        #expect(await delivered(device, to: "uid:b") == false)
        #expect(await delivered(device, to: "uid:a"))
    }

    @Test(arguments: writes) func aPassTheServerTookWhileSignedOutIsRemembered(_ writes: Int) async {
        let device = await unsent(for: nil)
        await Device(previous: device, writes: writes).entitlements.foreground()
        #expect(await delivered(device, to: "uid:b"))
    }

    @Test(arguments: writes) func aRememberedPassIsSentAfterASignIn(_ writes: Int) async {
        let device = await unsent(for: nil)
        await device.entitlements.foreground()
        let stopped = Device(previous: device, writes: writes)
        device.backend.isOnline = false
        stopped.signIn("uid:b")
        await stopped.entitlements.foreground()
        device.backend.isOnline = true
        #expect(await delivered(device, to: "uid:b"))
    }

    @Test(arguments: writes) func anUnsentPassFollowsAMerge(_ writes: Int) async {
        let device = await unsent(for: "uid:a")
        device.backend.merges = ["uid:a"]
        device.backend.postStatus = 503
        let stopped = Device(previous: device, writes: writes)
        stopped.signIn("uid:b", mergedFrom: "uid:a")
        await stopped.entitlements.foreground()
        device.backend.postStatus = 200
        #expect(await delivered(device, to: "uid:b"))
    }

    @Test(arguments: writes) func aRejectedPassIsSentForItsBuyerAfterAnUpdate(_ writes: Int) async {
        let device = await unsent(for: "uid:a")
        device.backend.judge = { _ in #"{"status":"rejected","reason":"bad_signature"}"# }
        await Device(previous: device, writes: writes).entitlements.foreground()
        device.backend.judge = { _ in #"{"status":"accepted","reason":null}"# }
        #expect(await delivered(device, to: "uid:b") == false)
        #expect(await delivered(device, to: "uid:a"))
    }

    @Test(arguments: writes) func aPassOfAnotherStoreAccountIsNotSentWhenTheAppStopsWhileItIsKept(_ writes: Int) async {
        let device = Device()
        device.signIn(nil)
        device.purchasing.accountID = "first"
        await Device(previous: device, writes: writes).entitlements.record([pass])
        device.purchasing.accountID = "second"
        #expect(await delivered(device, to: "uid:b") == false)
    }

    @Test(arguments: writes) func theAnswerOfThePersonBeforeIsNotUsed(_ writes: Int) async {
        let device = Device()
        device.signIn("uid:a")
        device.purchasing.transactions = [bought("1")]
        device.backend.answer = { _ in Backend.active("annual") }
        await device.entitlements.foreground()
        device.purchasing.transactions = []
        device.backend.isOnline = false
        let stopped = Device(previous: device, writes: writes)
        stopped.signIn("uid:b")
        await stopped.entitlements.foreground()
        let launched = Device(previous: device)
        #expect(await launched.entitlements.foreground().isPremium == false)
    }
}

struct RejectedPurchaseTests {
    private func rejecting(_ person: String?, _ transaction: StoreTransaction = bought("bad"), reason: String = "bad_signature") async -> Device {
        let device = Device()
        device.signIn(person)
        device.purchasing.transactions = [transaction]
        device.backend.judge = { _ in #"{"status":"rejected","reason":"\#(reason)"}"# }
        await device.entitlements.foreground()
        return device
    }

    @Test(arguments: [nil, "uid:a"]) func aRejectedPurchaseIsSentAndRecordedOnce(_ person: String?) async {
        let device = await rejecting(person)
        for _ in 0..<4 {
            device.pass(16 * minute)
            await device.entitlements.foreground()
        }
        await device.entitlements.record([bought("bad")])
        device.signIn("uid:b")
        await device.entitlements.foreground()
        let launched = Device(previous: device)
        launched.pass(16 * minute)
        await launched.entitlements.foreground()
        #expect(device.backend.sent.count == 1)
        #expect(device.rejections.products + launched.rejections.products == ["annual"])
        #expect(device.purchasing.finished.contains { $0.originalID == "bad" })
    }

    @Test func aRestoreSendsItAgainAndRecordsItNoMore() async {
        let device = await rejecting("uid:a")
        device.purchasing.restoreOutcome = .restored([bought("bad")])
        #expect(await device.entitlements.restore() == .nothingToRestore)
        #expect(device.backend.sent.count == 2)
        #expect(device.rejections.products == ["annual"])
        device.backend.judge = { _ in #"{"status":"accepted","reason":null}"# }
        device.backend.answer = { _ in Backend.active("annual") }
        #expect(await device.entitlements.restore() == .restored([bought("bad")]))
        device.pass(16 * minute)
        await device.entitlements.foreground()
        #expect(device.backend.sent.count == 4)
    }

    @Test(arguments: [nil, "uid:a"]) func aNewVersionSendsARejectedPurchaseOnceMore(_ person: String?) async {
        let device = await rejecting(person)
        let updated = Device(previous: device, version: "3.5.0")
        for _ in 0..<3 {
            updated.pass(16 * minute)
            await updated.entitlements.foreground()
        }
        #expect(device.backend.sent.count == 2)
        #expect(device.rejections.products + updated.rejections.products == ["annual"])
        device.backend.judge = { _ in #"{"status":"accepted","reason":null}"# }
        device.backend.answer = { _ in Backend.active("annual") }
        let repaired = Device(previous: device, version: "3.6.0")
        #expect(await repaired.entitlements.foreground().isPremium)
        #expect(repaired.store.record.ownership.rejected.isEmpty)
        #expect(repaired.rejections.products.isEmpty)
    }

    @Test(arguments: [nil, "uid:a"]) func aRejectedPassTheStoreNeverReturnsIsSentForItsBuyerAfterAnUpdate(_ person: String?) async {
        let device = await rejecting(person, bought("pass", "pass_30d"))
        device.purchasing.transactions = []
        device.backend.judge = { _ in #"{"status":"accepted","reason":null}"# }
        let updated = Device(previous: device, version: "3.5.0")
        device.backend.isOnline = false
        await updated.entitlements.foreground()
        device.backend.isOnline = true
        if person != nil {
            updated.signIn("uid:b")
            await updated.entitlements.foreground()
            #expect(updated.sent(for: "uid:b") == [])
        }
        let before = updated.sent(for: "uid:a").count
        updated.signIn("uid:a")
        await updated.entitlements.foreground()
        #expect(updated.sent(for: "uid:a").count == before + 1)
        #expect(updated.store.record.ownership.rejected.isEmpty)
        #expect(updated.store.record.unsent.isEmpty)
    }

    @Test(arguments: ["purchase_gone", "test_store"]) func aPurchaseThatCannotBecomeValidIsNotSentAfterAnUpdate(_ reason: String) async {
        let device = await rejecting("uid:a", reason: reason)
        await Device(previous: device, version: "3.5.0").entitlements.foreground()
        #expect(device.backend.sent.count == 1)
    }

    @Test func anAnswerIsStillReadWhenOnlyARejectedPurchaseIsLeft() async {
        let device = await rejecting(nil)
        device.backend.read = Backend.grant
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().source == .grant)
        device.backend.read = Backend.none
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium == false)
    }

    @Test func aPassTheServerRejectsLaterIsForgotten() async {
        let device = Device()
        device.signIn(nil)
        await device.entitlements.record([bought("pass", "pass_30d")])
        device.backend.judge = { _ in #"{"status":"rejected","reason":"purchase_gone"}"# }
        for _ in 0..<3 {
            device.pass(16 * minute)
            await device.entitlements.foreground()
        }
        #expect(device.backend.sent.count == 2)
        #expect(device.rejections.products == ["pass_30d"])
        #expect(device.store.record.ownership.unlinked.isEmpty)
    }
}

struct PostponedPurchaseTests {
    private func device(_ reason: String, premium: Bool = false) -> Device {
        let device = Device()
        device.backend.judge = { $0 == "wait" ? #"{"status":"retry_later","reason":"\#(reason)"}"# : #"{"status":"accepted","reason":null}"# }
        device.backend.answer = { _ in premium ? Backend.active("annual") : Backend.none }
        device.purchasing.transactions = [bought("ended", expires: start - day), bought("wait", expires: start - day)]
        return device
    }

    @Test func aPurchaseTheServerPostponedIsSentOnceEachTimeTheAppOpens() async {
        let device = device("payment_pending", premium: true)
        await device.entitlements.foreground()
        #expect(device.backend.sent.map(\.ids) == [["ended", "wait"]])
        await device.entitlements.foreground()
        #expect(device.backend.sent.map(\.ids) == [["ended", "wait"], ["wait"]])
        await device.entitlements.refresh()
        await device.entitlements.refresh()
        #expect(device.backend.sent.count == 2)
        #expect(device.store.record.unsent.map(\.originalID) == ["wait"])
    }

    @Test func aPurchaseThatDidNotReachTheServerIsSentOnceEachTimeTheAppOpens() async {
        let device = Device()
        device.backend.isOnline = false
        device.purchasing.transactions = [bought("1")]
        await device.entitlements.foreground()
        #expect(device.backend.sent.count == 1)
        await device.entitlements.refresh()
        #expect(device.backend.sent.count == 2)
    }

    @Test(arguments: [("payment_pending", RestoreOutcome.nothingToRestore), ("wrong_app", .nothingToRestore), ("store_unavailable", .failed(.network))])
    func aRestoreTellsAPostponedPurchaseFromABrokenConnection(_ reason: String, _ outcome: RestoreOutcome) async {
        #expect(await device(reason).entitlements.restore() == outcome)
        let offline = device(reason)
        offline.backend.isOnline = false
        #expect(await offline.entitlements.restore() == .failed(.network))
    }

    @Test func aPurchasePostponedForAnotherReasonDoesNotFailTheRestoreOfTheRest() async {
        let device = device("store_unavailable")
        await device.entitlements.foreground()
        device.purchasing.restoreOutcome = .restored([bought("ended", expires: start - day)])
        #expect(await device.entitlements.restore() == .nothingToRestore)
    }

    @Test func aPurchaseTheStoreCannotConfirmNowKeepsItsLastAnswerWhileSignedOut() async {
        let device = Device()
        device.signIn(nil)
        device.purchasing.transactions = [bought("wait", "retired")]
        device.backend.answer = { _ in Backend.active("retired") }
        #expect(await device.entitlements.foreground().isPremium)
        device.backend.answer = { _ in Backend.none }
        device.backend.judge = { _ in #"{"status":"retry_later","reason":"store_unavailable"}"# }
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium)
        device.pass(31 * day)
        #expect(await device.entitlements.foreground().isPremium == false)
    }
}

struct StoreAccountChangeTests {
    @Test func aSubscriptionTheStoreNoLongerReturnsIsNotSentForTheNextPerson() async {
        let device = Device()
        device.signIn(nil)
        await device.entitlements.record([bought("guest")])
        device.purchasing.transactions = [bought("another")]
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == ["another"])
        #expect(device.store.record.ownership.unlinked.map(\.originalID) == ["guest"])
        device.purchasing.transactions = [bought("guest")]
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == ["another", "guest"])
        #expect(device.store.record.ownership.unlinked.isEmpty)
    }

    @Test func aUsedUpPassIsSentUnlessAnotherPurchaseShowsThatTheAccountChanged() async {
        let same = Device()
        same.signIn(nil)
        await same.entitlements.record([bought("pass", "pass_30d")])
        same.signIn("uid:b")
        await same.entitlements.foreground()
        #expect(same.sent(for: "uid:b") == ["pass"])
        let changed = Device()
        changed.signIn(nil)
        await changed.entitlements.record([bought("pass", "pass_30d"), bought("guest")])
        changed.signIn("uid:b")
        await changed.entitlements.foreground()
        #expect(changed.sent(for: "uid:b") == [])
        #expect(changed.store.record.ownership.unlinked.count == 2)
    }

    @Test func aPassIsKeptAndSentAfterARefundOfTheSubscription() async {
        let device = Device()
        device.signIn(nil)
        await device.entitlements.record([bought("pass", "pass_30d"), bought("guest", expires: start + 10 * day)])
        await device.entitlements.foreground()
        #expect(device.store.record.ownership.unlinked.count == 2)
        device.pass(11 * day)
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == ["pass"])
    }

    @Test func aChangeOfThePlanDoesNotHoldAPass() async {
        let device = Device()
        device.signIn(nil)
        await device.entitlements.record([bought("pass", "pass_30d"), bought("sub", "monthly")])
        device.purchasing.transactions = [bought("sub", "annual")]
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(Set(device.sent(for: "uid:b")) == ["pass", "sub"])
    }

    @Test func aPurchaseThatNeverReachedTheServerFollowsTheSameRule() async {
        let device = Device()
        device.signIn(nil)
        device.backend.isOnline = false
        await device.entitlements.record([bought("guest")])
        device.backend.isOnline = true
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == [])
        #expect(device.store.record.unsent.isEmpty)
        #expect(device.store.record.ownership.unlinked.map(\.originalID) == ["guest"])
    }
}

struct StoreAccountIDTests {
    private func holding(_ others: [StoreTransaction] = []) async -> Device {
        let device = Device()
        device.signIn(nil)
        device.purchasing.accountID = "first"
        device.backend.answer = { $0.contains("pass") ? Backend.active("pass_30d") : Backend.none }
        #expect(await device.entitlements.record([bought("pass", "pass_30d")] + others).isPremium)
        return device
    }

    @Test func aPassOfAnotherStoreAccountIsNotSentWhileSignedOut() async {
        let device = await holding()
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium)
        device.purchasing.accountID = "second"
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium == false)
        #expect(device.backend.sent.count == 2)
        device.purchasing.accountID = "first"
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium)
    }

    @Test func aPassOfAnotherStoreAccountIsNotSentForTheNextPerson() async {
        let device = await holding()
        device.purchasing.accountID = "second"
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == [])
        #expect(device.store.record.ownership.unlinked.map(\.originalID) == ["pass"])
        device.purchasing.accountID = "first"
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == ["pass"])
        #expect(device.store.record.ownership.unlinked.isEmpty)
    }

    @Test func aPassOfTheSameStoreAccountIsSentAlthoughASubscriptionIsMissing() async {
        let device = await holding([bought("guest")])
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.sent(for: "uid:b") == ["pass"])
    }

    @Test func aStoreAccountThatCannotBeReadChangesNothing() async {
        let device = await holding()
        device.purchasing.accountID = nil
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium)
    }

    @Test func anEndedSubscriptionTheStoreNoLongerReturnsIsForgotten() async {
        let device = Device()
        device.signIn(nil)
        await device.entitlements.record([bought("guest", expires: start + day)])
        device.pass(2 * day)
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.store.record.ownership.unlinked.isEmpty)
    }
}

struct MergedPersonTests {
    private func leaving(_ next: String, mergedFrom: String? = nil, signsOut: Bool = false, merges: Set<String> = [], mergesStatus: Int = 200) async -> Device {
        let device = Device()
        device.signIn("uid:a")
        device.backend.postStatus = 503
        await device.entitlements.record([bought("waited")])
        if signsOut {
            device.signIn(nil)
            await device.entitlements.foreground()
        }
        device.backend.postStatus = 200
        device.backend.merges = merges
        device.backend.mergesStatus = mergesStatus
        device.signIn(next, mergedFrom: mergedFrom)
        await device.entitlements.foreground()
        return device
    }

    private func waits(_ device: Device) -> [String]? { device.store.record.ownership.waiting["uid:a"]?.map(\.originalID) }

    private let asked = Backend.Asked(into: "uid:b", from: ["uid:a"])

    @Test(arguments: [false, true]) func thePurchasesThatWaitMoveOnlyFromThePersonTheServerNames(_ signsOut: Bool) async {
        let merged = await leaving("uid:b", mergedFrom: "uid:a", signsOut: signsOut)
        #expect(merged.sent(for: "uid:b") == ["waited"])
        #expect(merged.store.record.unsent.isEmpty && merged.store.record.ownership.waiting.isEmpty)
        #expect(merged.backend.asked == [])
        let other = await leaving("uid:b", mergedFrom: "uid:other", signsOut: signsOut)
        #expect(other.sent(for: "uid:b") == [])
        #expect(waits(other) == ["waited"])
    }

    @Test func aMergeWithoutANameIsAskedAndOnlyTheAnswerMoves() async {
        let merged = await leaving("uid:b", merges: ["uid:a"])
        #expect(merged.backend.asked == [asked])
        #expect(merged.sent(for: "uid:b") == ["waited"])
        #expect(merged.store.record.ownership.waiting.isEmpty)
        let other = await leaving("uid:b")
        await other.entitlements.foreground()
        await other.entitlements.foreground()
        #expect(other.backend.asked == [asked])
        #expect(other.sent(for: "uid:b") == [])
        #expect(waits(other) == ["waited"])
    }

    @Test func aMergeIsAskedAgainAfterAFailureAnIdentityAndALaunch() async {
        let device = await leaving("uid:b", mergesStatus: 503)
        device.backend.mergesStatus = 200
        await device.entitlements.foreground()
        #expect(device.backend.asked.count == 2)
        device.signIn("uid:b")
        await device.entitlements.foreground()
        #expect(device.backend.asked.count == 3)
        let launched = Device(previous: device)
        launched.backend.merges = ["uid:a"]
        await launched.entitlements.foreground()
        #expect(launched.backend.asked.count == 4)
        #expect(launched.sent(for: "uid:b") == ["waited"])
    }

    @Test func nothingIsAskedWithoutAPersonOrPurchasesThatWait() async {
        #expect(await leaving("uid:a").backend.asked == [])
        let device = await leaving("uid:b")
        let before = device.backend.asked.count
        device.signIn(nil)
        await device.entitlements.foreground()
        #expect(device.backend.asked.count == before)
    }

    @Test func aReadThatLeavesOutThePurchaseOfAnotherPersonKeepsThePremiumOfTheStore() async {
        let device = Device()
        device.signIn("uid:a")
        device.purchasing.transactions = [bought("1")]
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start + 30 * day)
        device.backend.answer = { _ in Backend.active("annual") }
        #expect(await device.entitlements.foreground().isPremium)
        device.backend.postStatus = 503
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium)
        _ = await device.stack.me.refresh(force: true)
        #expect(await device.entitlements.refresh(force: true).isPremium)
    }
}

struct EarlyAnswerTests {
    @Test(.timeLimit(.minutes(1))) func anotherPersonDoesNotSeeThePremiumOfThePersonBeforeWhileTheServerIsAsked() async {
        let device = Device()
        device.signIn("uid:a")
        device.backend.read = Backend.active("annual")
        #expect(await device.entitlements.foreground().isPremium)
        device.backend.isHeld = true
        device.signIn("uid:b")
        let reading = Task { await device.entitlements.foreground() }
        while device.entitlements.current.isPremium { await Task.yield() }
        #expect(await device.entitlements.ready(timeout: .milliseconds(50)) == nil)
        device.backend.release()
        #expect(await reading.value.isPremium)
    }

    private func cached(_ state: EntitlementState) -> EntitlementCache {
        let answer = ServerEntitlement(active: state == .active, source: .store, productID: "annual", state: state, expiresAt: start + day, willRenew: true, grant: nil)
        return EntitlementCache(entitlement: answer, readAt: start - 60 * minute)
    }

    @Test func thePremiumOfTheStoreIsAnsweredBeforeTheServerAndCorrectedByIt() async {
        let device = Device(cache: cached(.active))
        device.backend.isHeld = true
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start + day)
        device.purchasing.transactions = [bought("1")]
        let reading = Task { await device.entitlements.foreground() }
        #expect(await device.entitlements.ready(timeout: .seconds(5))?.isPremium == true)
        device.purchasing.entitlement = nil
        device.backend.answer = { _ in Backend.active("annual", state: "revoked") }
        device.backend.release()
        await reading.value
        device.purchasing.transactions = []
        device.backend.read = Backend.active("annual", state: "revoked")
        #expect(await device.entitlements.refresh(force: true).state == .revoked)
    }

    @Test(arguments: [EntitlementState.revoked, .active]) func aRefundWaitsForTheServerAndAKeptPremiumDoesNot(_ state: EntitlementState) async {
        let device = Device(cache: cached(state))
        device.backend.isHeld = true
        if state == .revoked { device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start + day) }
        let reading = Task { await device.entitlements.foreground() }
        #expect(await device.entitlements.ready(timeout: .milliseconds(50))?.isPremium == (state == .active ? true : nil))
        device.backend.release()
        _ = await reading.value
    }
}

struct DefaultGraceTests {
    private func offline(after time: TimeInterval, _ body: String = Backend.active("annual", days: 1)) async -> Entitlement {
        let device = Device()
        device.backend.read = body
        await device.entitlements.refresh()
        device.backend.isOnline = false
        device.pass(time)
        return await device.entitlements.refresh()
    }

    @Test func aSubscriptionStaysPremiumForThreeDaysWhenNothingCanBeRead() async {
        let late = await offline(after: 4 * day - 1)
        #expect(late.isPremium && late.state == .grace)
        #expect(await offline(after: 4 * day).isPremium == false)
    }

    @Test func aRefundAnEndedOrACancelledSubscriptionHasNoGrace() async {
        for state in ["revoked", "expired"] {
            #expect(await offline(after: 2 * day, Backend.active("annual", days: 1, state: state)).isPremium == false)
        }
        #expect(await offline(after: 2 * day, Backend.active("annual", days: 1, renews: false)).isPremium == false)
    }

    @Test(arguments: ["revoked", "expired", "cancelled"]) func theStoreAnswerDoesNotGiveThemAGraceEither(_ state: String) async {
        let device = Device()
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start + day)
        device.backend.read = state == "cancelled" ? Backend.active("annual", days: 1, renews: false) : Backend.active("annual", days: 1, state: state)
        await device.entitlements.refresh()
        device.backend.isOnline = false
        device.purchasing.entitlement = nil
        device.pass(2 * day)
        #expect(await device.entitlements.refresh().isPremium == false)
    }

    @Test func aSignedOutPersonWhoseSubscriptionEndedHasNoGraceWhileTheServerAnswers() async {
        let device = Device()
        device.signIn(nil)
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start + day)
        device.purchasing.transactions = [bought("1", expires: start + day)]
        device.backend.answer = { _ in Backend.active("annual", days: 1) }
        #expect(await device.entitlements.foreground().isPremium)
        device.purchasing.entitlement = nil
        device.purchasing.transactions = []
        device.pass(2 * day)
        #expect(await device.entitlements.foreground().isPremium == false)
        device.backend.isOnline = false
        device.pass(16 * minute)
        #expect(await device.entitlements.foreground().isPremium == false)
    }
}
