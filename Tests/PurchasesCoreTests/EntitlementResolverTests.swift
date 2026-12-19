import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) { self.value = value }

    var now: Date { lock.withLock { value } }

    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [PurchasesEvent] = []

    var events: [PurchasesEvent] { lock.withLock { stored } }

    func record(_ event: PurchasesEvent) { lock.withLock { stored.append(event) } }
}

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let catalog = PurchaseCatalog(offerings: [
    "default": [
        .init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual"),
        .init(id: "$rc_monthly", plan: .monthly, ios: "app_premium_monthly"),
    ],
])

private let premium = ServerEntitlement(active: true, source: .store, productID: "app_premium_annual", state: .active,
                                        expiresAt: start.addingTimeInterval(86_400 * 365), willRenew: true, grant: nil)
private let none = ServerEntitlement(active: false, source: nil, productID: nil, state: .none, expiresAt: nil, willRenew: nil, grant: nil)

private func transaction(_ id: String, product: String = "app_premium_monthly", expires: Date? = start.addingTimeInterval(86_400 * 30)) -> StoreTransaction {
    StoreTransaction(store: .appStore, productID: product, originalID: id, purchasedAt: start, expiresAt: expires, environment: .sandbox,
                     signed: "jws.\(id)")
}

private struct Harness {
    let clock = Clock(start)
    let purchasing: FakePurchasing
    let server: FakeEntitlementServer
    let store: MemoryEntitlementStore
    let overriding = FakeEntitlementOverriding()
    let recorder = Recorder()
    let resolver: EntitlementResolver

    init(purchasing: FakePurchasing = FakePurchasing(), server: FakeEntitlementServer = FakeEntitlementServer(answer: none),
         store: MemoryEntitlementStore = MemoryEntitlementStore()) {
        self.purchasing = purchasing
        self.server = server
        self.store = store
        let clock = clock
        let recorder = recorder
        resolver = EntitlementResolver(purchasing: purchasing, server: server, store: store, catalog: { catalog }, overriding: overriding,
                                       now: { clock.now }, track: { recorder.record($0) })
    }
}

struct EntitlementResolverTests {
    @Test func theFirstAnswerIsNotPremiumUntilSomethingIsRead() {
        let harness = Harness()
        #expect(harness.resolver.current == .initial)
        #expect(harness.resolver.current.checkedAt == nil)
    }

    @Test func aFreshCacheIsUsedWithoutReadingTheServerAndAStaleOneIsReadAgain() async {
        let harness = Harness(server: FakeEntitlementServer(answer: premium))
        let first = await harness.resolver.refresh()
        #expect(first.isPremium && first.source == .store && first.plan == .annual)
        #expect(harness.server.reads == 1)
        harness.clock.advance(15 * 60)
        await harness.resolver.refresh()
        #expect(harness.server.reads == 1)
        harness.clock.advance(1)
        await harness.resolver.refresh()
        #expect(harness.server.reads == 2)
        await harness.resolver.refresh(force: true)
        #expect(harness.server.reads == 3)
    }

    @Test func whenTheServerIsUnreachableTheStoreDecides() async {
        let purchasing = FakePurchasing(storeEntitlement: StoreEntitlement(productID: "app_premium_monthly", expiresAt: start.addingTimeInterval(3600)))
        let harness = Harness(purchasing: purchasing, server: FakeEntitlementServer(answer: nil))
        let answer = await harness.resolver.refresh()
        #expect(answer.isPremium && answer.source == .local && answer.plan == .monthly && answer.checkedAt == nil)
    }

    @Test func theOverrideWinsAndTheServerIsNotRead() async {
        let harness = Harness(server: FakeEntitlementServer(answer: premium))
        harness.overriding.value = EntitlementOverride(kind: .free)
        let answer = await harness.resolver.refresh()
        #expect(!answer.isPremium && answer.source == .override && answer.state == .none)
        #expect(harness.server.reads == 0)
    }

    @Test func updatesAndTheEventComeOnlyWhenTheAnswerChanges() async {
        let harness = Harness(server: FakeEntitlementServer(answer: none))
        let updates = harness.resolver.updates
        await harness.resolver.refresh(force: true)
        harness.clock.advance(60)
        await harness.resolver.refresh(force: true)
        #expect(harness.recorder.events.count == 1)
        harness.server.answer = premium
        await harness.resolver.refresh(force: true)
        var iterator = updates.makeAsyncIterator()
        let first = await iterator.next()
        let second = await iterator.next()
        #expect(first?.isPremium == false && first?.source == .store)
        #expect(second?.isPremium == true)
        #expect(harness.recorder.events.last == PurchasesEvent(name: "entitlement_changed", props: [
            "from": .bool(false), "to": .bool(true), "state": .string("active"), "source": .string("store"), "plan": .string("annual"),
        ]))
        #expect(harness.recorder.events.count == 2)
    }

    @Test func readyWaitsForTheFirstAnswer() async {
        let harness = Harness(server: FakeEntitlementServer(answer: premium))
        async let waited = harness.resolver.ready(timeout: .seconds(5))
        try? await Task.sleep(for: .milliseconds(20))
        await harness.resolver.refresh()
        #expect(await waited?.isPremium == true)
        #expect(await harness.resolver.ready(timeout: .zero)?.isPremium == true)
    }

    @Test func readyGivesNothingAfterTheTimeout() async {
        let harness = Harness()
        let answer = await harness.resolver.ready(timeout: .milliseconds(10))
        #expect(answer == nil)
        #expect(harness.resolver.current == .initial)
    }

    @Test func startSendsTheCurrentTransactionsOnceUntilTheyChange() async throws {
        let purchasing = FakePurchasing(transactions: [transaction("t1")])
        let harness = Harness(purchasing: purchasing, server: FakeEntitlementServer(answer: premium))
        harness.resolver.start(foregrounds: AsyncStream { $0.finish() })
        _ = await harness.resolver.ready(timeout: .seconds(5))
        try await waitUntil { harness.server.sent.count == 1 }
        harness.resolver.stop()
        let again = EntitlementResolver(purchasing: purchasing, server: harness.server, store: harness.store, catalog: { catalog })
        await again.foreground()
        #expect(harness.server.sent.count == 1)
        purchasing.transactions = [transaction("t1"), transaction("t2")]
        await again.foreground()
        #expect(harness.server.sent.count == 2)
        #expect(harness.server.sent.last?.map(\.originalID) == ["t1", "t2"])
    }

    @Test func unsentTransactionsWaitAndTheOldestAreDroppedPastFifty() async {
        let server = FakeEntitlementServer(answer: nil)
        let harness = Harness(server: server)
        for index in 0..<55 {
            harness.purchasing.purchaseOutcome = .purchased(transaction("p\(index)"))
            _ = await harness.resolver.purchase(PurchasePackage(id: "$rc_monthly", offering: "default", productID: "app_premium_monthly",
                                                                plan: .monthly, price: "¥500"))
        }
        #expect(harness.store.unsent.count == 50)
        #expect(harness.store.unsent.first?.originalID == "p5")
        server.answer = premium
        await harness.resolver.foreground()
        #expect(harness.store.unsent.isEmpty)
        #expect(server.sent.map(\.count) == [50])
    }

    @Test func aPurchaseIsSentAndTheAnswerFromTheServerIsUsed() async {
        let harness = Harness(server: FakeEntitlementServer(answer: premium))
        let package = PurchasePackage(id: "$rc_annual", offering: "default", productID: "app_premium_annual", plan: .annual, price: "¥6,000")
        let outcome = await harness.resolver.purchase(package)
        guard case .purchased = outcome else { Issue.record("not purchased"); return }
        #expect(harness.server.sent.count == 1)
        #expect(harness.server.reads == 0)
        #expect(harness.resolver.current.isPremium)
        #expect(harness.purchasing.purchases.map(\.package.offering) == ["default"])
    }

    @Test func aRestoreIsRecorded() async {
        let purchasing = FakePurchasing(restoreOutcome: .failed(.store(code: "Cancelled Here")))
        let harness = Harness(purchasing: purchasing)
        _ = await harness.resolver.restore()
        purchasing.restoreOutcome = .restored([transaction("r1")])
        _ = await harness.resolver.restore()
        let restored = harness.recorder.events.filter { $0.name == "purchase_restored" }
        #expect(restored.map(\.props) == [
            ["result": .string("failed"), "count": .int(0), "failure": .string("cancelled_here")],
            ["result": .string("restored"), "count": .int(1)],
        ])
    }

    @Test func aTransactionFromTheStreamIsSent() async throws {
        let harness = Harness(server: FakeEntitlementServer(answer: premium))
        harness.resolver.start(foregrounds: AsyncStream { $0.finish() })
        _ = await harness.resolver.ready(timeout: .seconds(5))
        try await Task.sleep(for: .milliseconds(20))
        harness.purchasing.emit(transaction("u1"))
        try await waitUntil { harness.server.sent.flatMap { $0 }.contains { $0.originalID == "u1" } }
        harness.resolver.stop()
    }

    @Test func aForegroundReadsAgainOnlyWhenTheCacheIsOld() async throws {
        let harness = Harness(server: FakeEntitlementServer(answer: premium))
        let (foregrounds, foreground) = AsyncStream<Void>.makeStream()
        harness.resolver.start(foregrounds: foregrounds)
        _ = await harness.resolver.ready(timeout: .seconds(5))
        try await waitUntil { harness.server.reads == 1 }
        foreground.yield()
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.server.reads == 1)
        harness.clock.advance(16 * 60)
        foreground.yield()
        try await waitUntil { harness.server.reads == 2 }
        harness.resolver.stop()
    }

    @Test func theCatalogReadsTheManifestPaywall() throws {
        let json = #"""
        {"entitlement":"premium","offerings":{
          "default":{"packages":[{"id":"$rc_annual","plan":"annual","ios":"app_premium_annual","android":{"product":"premium","base_plan":"annual"}},
                                 {"id":"$rc_monthly","plan":"monthly","ios":"app_premium_monthly"}]},
          "annual_offer":{"packages":[{"id":"$rc_annual","plan":"annual","ios":"app_premium_annual_intro"}]}}}
        """#
        let parsed = try PurchaseCatalog(json: Data(json.utf8))
        #expect(parsed.entitlement == "premium")
        #expect(parsed.packages("default")?.map(\.id) == ["$rc_annual", "$rc_monthly"])
        #expect(parsed.packages("annual_offer")?.first?.ios == "app_premium_annual_intro")
        #expect(parsed.plan(productID: "app_premium_annual_intro") == .annual)
        #expect(parsed.iosProducts.count == 3)
        #expect(parsed.androidProducts == ["premium"])
        #expect(parsed.plan(productID: "premium", basePlan: "annual") == .annual)
        #expect(parsed.allPackages.first?.android == PurchaseAndroidProduct(product: "premium", basePlan: "annual"))
        let skipped = try PurchaseCatalog(json: Data(#"{"offerings":{"Bad":{"packages":[]}}}"#.utf8))
        #expect(skipped.offerings.isEmpty)
        #expect(throws: PurchaseCatalogError.noOfferings) { try PurchaseCatalog(json: Data(#"{}"#.utf8)) }
    }

    @Test func theStrongestStoreTransactionWins() {
        let products: Set<String> = ["app_premium_annual", "app_premium_monthly"]
        let lifetime = transaction("l", product: "app_premium_annual", expires: nil)
        let expired = transaction("e", expires: start.addingTimeInterval(-1))
        let other = transaction("o", product: "other", expires: nil)
        #expect(StoreEntitlement.strongest([transaction("m"), lifetime], products: products, now: start)?.expiresAt == nil)
        #expect(StoreEntitlement.strongest([expired, other], products: products, now: start) == nil)
    }
}

private func waitUntil(_ condition: @Sendable () -> Bool) async throws {
    for _ in 0..<200 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("timed out")
}
