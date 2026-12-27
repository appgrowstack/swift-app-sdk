import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = start

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private actor Gate {
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if !opened { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        opened = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [PurchasesEvent] = []

    func add(_ event: PurchasesEvent) { lock.withLock { stored.append(event) } }

    func named(_ name: String) -> [PurchasesEvent] { lock.withLock { stored.filter { $0.name == name } } }
}

private final class RefusingServer: EntitlementServer, @unchecked Sendable {
    private let lock = NSLock()
    private let refused: String
    private var stored: [[String]] = []

    init(refused: String) { self.refused = refused }

    var sent: [[String]] { lock.withLock { stored } }

    func read() async -> ServerEntitlement? { none }

    func send(_ asked: [StoreTransaction], person: String?, refreshing: [StoreTransaction]) async -> EntitlementSending {
        let transactions = asked + refreshing
        lock.withLock { stored.append(transactions.map(\.originalID)) }
        return EntitlementSending(answer: none, rejected: transactions.filter { $0.originalID == refused }.map { RejectedTransaction(transaction: $0, reason: "bad_signature") })
    }
}

private let catalog = PurchaseCatalog(offerings: [
    "default": [
        .init(id: "yearly", plan: .annual, ios: "single", android: .init(product: "premium", basePlan: "annual")),
        .init(id: "by_month", plan: .monthly, android: .init(product: "premium", basePlan: "monthly")),
        .init(id: "pass", plan: .pass, ios: "pass_30d", passLength: PurchasePeriod(unit: .day, value: 30)),
    ],
])

private let package = PurchasePackage(id: "yearly", offering: "default", productID: "single", plan: .annual, price: "¥6,000")
private let none = ServerEntitlement(active: false, source: nil, productID: nil, state: .none, expiresAt: nil, willRenew: nil, grant: nil)

private func answer(until end: Date?, product: String = "single") -> ServerEntitlement {
    ServerEntitlement(active: true, source: .store, productID: product, state: .active, expiresAt: end, willRenew: true, grant: nil)
}

private func transaction(_ id: String, product: String = "single", at: Date = start, expires: Date? = nil, revoked: Date? = nil) -> StoreTransaction {
    StoreTransaction(store: .appStore, productID: product, originalID: id, purchasedAt: at, expiresAt: expires, revokedAt: revoked,
                     environment: .sandbox, signed: "jws.\(id)")
}

private final class SlowServer: EntitlementServer, @unchecked Sendable {
    private let lock = NSLock()
    private var finishedSending = false
    let gate = Gate()

    var hasSent: Bool { lock.withLock { finishedSending } }

    func read() async -> ServerEntitlement? { none }

    func send(_ asked: [StoreTransaction], person: String?, refreshing: [StoreTransaction]) async -> EntitlementSending {
        await gate.wait()
        lock.withLock { finishedSending = true }
        return EntitlementSending(answer: answer(until: start + 30 * day))
    }
}

private struct HeldServer: EntitlementServer {
    let gate: Gate

    func read() async -> ServerEntitlement? {
        await gate.wait()
        return none
    }

    func send(_ asked: [StoreTransaction], person: String?, refreshing: [StoreTransaction]) async -> EntitlementSending {
        EntitlementSending(answer: await read())
    }
}

struct EntitlementSafetyTests {
    private let clock = Clock()

    private func resolver(_ purchasing: any StorePurchasing = FakePurchasing(), server: any EntitlementServer = FakeEntitlementServer(answer: none),
                          store: any EntitlementStore = MemoryEntitlementStore(), app: (any AppEntitlementReading)? = nil) -> EntitlementResolver {
        let clock = clock
        return EntitlementResolver(purchasing: purchasing, server: server, store: store, catalog: { catalog }, app: app, grace: 0, now: { clock.now })
    }

    @Test func anAnswerReadAfterNowIsReadAgain() async {
        let server = FakeEntitlementServer(answer: none)
        let store = MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: answer(until: start + 90 * day), readAt: start + 60 * day)))
        #expect(await resolver(server: server, store: store).refresh().isPremium == false)
        #expect(server.reads == 1)
    }

    @Test func aFreshAnswerThatHasEndedIsReadAgain() async {
        let server = FakeEntitlementServer(answer: nil)
        let store = MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: answer(until: start - 1), readAt: start - 60)))
        #expect(await resolver(server: server, store: store).refresh().isPremium == false)
        #expect(server.reads == 1)
    }

    @Test func aRenewalOrASecondPurchaseOfTheSameSubscriptionIsSent() async {
        let server = FakeEntitlementServer(answer: answer(until: start + 30 * day))
        let purchasing = FakePurchasing(transactions: [transaction("original", expires: start + 30 * day)])
        let resolver = resolver(purchasing, server: server)
        await resolver.foreground()
        await resolver.foreground()
        #expect(server.sent.count == 1)
        purchasing.transactions = [transaction("original", at: start + 30 * day, expires: start + 60 * day)]
        await resolver.foreground()
        #expect(server.sent.count == 2)
    }

    @Test func aTransactionIsKeptBeforeItIsFinished() async {
        let store = MemoryEntitlementStore()
        let fake = FakePurchasing(purchaseOutcome: .purchased(transaction("bought")))
        fake.onFinish = { finished in #expect(store.record.unsent.last == finished) }
        let resolver = resolver(fake, server: FakeEntitlementServer(answer: nil), store: store)
        _ = await resolver.purchase(package)
        await resolver.record([transaction("renewed")])
        #expect(fake.finished.map(\.originalID) == ["bought", "renewed"])
        #expect(store.record.unsent.map(\.originalID) == ["bought", "renewed"])
    }

    @Test(.timeLimit(.minutes(1))) func aPurchaseIsPremiumBeforeItIsSent() async {
        let bought = transaction("bought", expires: start + 30 * day)
        let fake = FakePurchasing(purchaseOutcome: .purchased(bought))
        fake.onFinish = { [weak fake] _ in
            fake?.transactions = [bought]
            fake?.entitlement = StoreEntitlement(productID: "single", expiresAt: start + 30 * day)
        }
        let server = SlowServer()
        let resolver = resolver(fake, server: server)
        resolver.start(foregrounds: AsyncStream { $0.finish() })
        _ = await resolver.ready()
        #expect(resolver.current.isPremium == false)
        #expect(await resolver.purchase(package) == .purchased(bought))
        #expect(resolver.current.isPremium && !server.hasSent)
        await server.gate.open()
        #expect(await resolver.refresh().source == .store)
        resolver.stop()
    }

    @Test(.timeLimit(.minutes(1))) func anAppEntitlementThatHasNotEndedIsTheFirstAnswer() async {
        let grant = EntitlementGrant(kind: .app, reason: "family", until: start + day, by: nil)
        let held = Gate()
        for (until, first) in [(start + day, true as Bool?), (start - 1, nil)] {
            let kept = AppEntitlementCache(grant: EntitlementGrant(kind: grant.kind, reason: grant.reason, until: until, by: nil), readAt: start - 3600)
            let store = MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: none, readAt: start - 3600), app: kept))
            let resolver = resolver(server: HeldServer(gate: held), store: store, app: FakeAppEntitlement(.unavailable))
            let reading = Task { await resolver.foreground() }
            #expect(await resolver.ready(timeout: .milliseconds(100))?.isPremium == first)
            reading.cancel()
        }
        await held.open()
    }

    @Test func forgettingReturnsToTheInitialAnswerAndTellsIt() async {
        let resolver = resolver(server: FakeEntitlementServer(answer: answer(until: start + day)))
        var updates = resolver.updates.makeAsyncIterator()
        await resolver.refresh()
        await resolver.forget()
        #expect(resolver.current == .initial)
        #expect(await updates.next()?.isPremium == true)
        #expect(await updates.next() == .initial)
        #expect(await resolver.ready(timeout: .milliseconds(10)) == nil)
        #expect(await resolver.refresh().isPremium)
    }

    @Test func anAppEntitlementOfAnAppThatNoLongerGivesOneIsNotUsed() async {
        let kept = AppEntitlementCache(grant: EntitlementGrant(kind: .app, reason: "family", until: nil, by: nil), readAt: start - 3600)
        let store = MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: none, readAt: start - 3600), app: kept))
        let clock = clock
        let resolver = EntitlementResolver(purchasing: FakePurchasing(), server: FakeEntitlementServer(answer: none), store: store, now: { clock.now })
        var updates = resolver.updates.makeAsyncIterator()
        await resolver.foreground()
        #expect(await updates.next()?.isPremium == false)
    }

    @Test func forgettingWhileARequestRunsReturnsAtOnceAndDropsItsAnswer() async {
        let server = SlowServer()
        let store = MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: answer(until: start + day), readAt: start - 3600)))
        let purchasing = FakePurchasing(transactions: [transaction("1", expires: start + day)])
        purchasing.entitlement = StoreEntitlement(productID: "single", expiresAt: start + day)
        let resolver = resolver(purchasing, server: server, store: store)
        var updates = resolver.updates.makeAsyncIterator()
        let reading = Task { await resolver.foreground() }
        #expect(await updates.next()?.isPremium == true)
        let forgetting = Task { await resolver.forget() }
        #expect(await updates.next() == .initial)
        await server.gate.open()
        #expect(await reading.value == .initial)
        await forgetting.value
        #expect(resolver.current == .initial)
        #expect(resolver.cachedAt == nil)
        #expect(resolver.storeAnswer == nil)
        #expect(resolver.nextCheck == nil)
    }

    @Test func aRefusedPurchaseIsRecordedAndNotSentAgain() async {
        let recorded = Events()
        let store = MemoryEntitlementStore()
        let fake = FakePurchasing(transactions: [transaction("bad"), transaction("good")])
        let server = RefusingServer(refused: "bad")
        func launch() -> EntitlementResolver {
            EntitlementResolver(purchasing: fake, server: server, store: store, catalog: { catalog }, now: { start }, track: { recorded.add($0) })
        }
        let resolver = launch()
        await resolver.foreground()
        await resolver.foreground()
        #expect(server.sent == [["bad", "good"]])
        #expect(recorded.named("purchase_rejected").map(\.props) == [["store": .string("app_store"), "product_id": .string("single"), "reason": .string("bad_signature")]])
        await launch().foreground()
        #expect(server.sent.count == 1 && store.record.unsent.isEmpty)
    }

    @Test func aRefusedPurchaseIsRecordedInTheShapeOfTheCatalog() {
        let long = StoreTransaction(store: .playStore, productID: "パス " + String(repeating: "x", count: 80), originalID: "o", purchasedAt: start,
                                    environment: .sandbox, signed: "s")
        let event = PurchasesEvent.purchaseRejected(RejectedTransaction(transaction: long, reason: "Not Seen/Before"))
        #expect(event.props == ["store": .string("play_store"), "product_id": .string("---" + String(repeating: "x", count: 61)), "reason": .string("not_seen_before")])
    }

    @Test(arguments: [("monthly", PurchasePlan.monthly), ("annual", .annual)]) func theBasePlanOfTheAnswerDecidesThePlan(_ basePlan: String, _ plan: PurchasePlan) async throws {
        let body: [String: Any] = ["active": true, "source": "store", "product_id": "premium", "base_plan": basePlan, "state": "active",
                                   "expires_at": (start + day).timeIntervalSince1970 * 1000, "will_renew": true]
        let answer = try #require(ServerEntitlement(json: body))
        #expect(await resolver(server: FakeEntitlementServer(answer: answer)).refresh().plan == plan)
        let kept = try JSONDecoder().decode(ServerEntitlement.self, from: JSONEncoder().encode(answer))
        #expect(kept.basePlan == basePlan)
        #expect(ServerEntitlement(json: body.filter { $0.key != "base_plan" })?.basePlan == nil)
        #expect(ServerEntitlement(json: body.merging(["base_plan": NSNull()]) { $1 })?.basePlan == nil)
    }

    @Test func aSecondPurchaseDuringAPurchaseOpensNoScreen() async {
        let gate = Gate()
        let fake = FakePurchasing(purchaseOutcome: .purchased(transaction("bought")))
        fake.beforePurchase = { await gate.wait() }
        let resolver = resolver(fake)
        async let first = resolver.purchase(package)
        while fake.purchases.isEmpty { await Task.yield() }
        let second = Task { await resolver.purchase(package) }
        for _ in 0..<50 { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(fake.purchases.count == 1)
        await gate.open()
        #expect(await first == .purchased(transaction("bought")))
        #expect(await second.value == .cancelled)
        #expect(await resolver.purchase(package) == .purchased(transaction("bought")))
    }

    @Test func aRestoreIsWhatTheServerSays() async {
        let retired = transaction("r", product: "retired")
        let server = FakeEntitlementServer(answer: answer(until: start + day, product: "retired"))
        let purchasing = FakePurchasing(restoreOutcome: .restored([retired]))
        #expect(await resolver(purchasing, server: server).restore() == .restored([retired]))
        server.answer = none
        #expect(await resolver(purchasing, server: server).restore() == .nothingToRestore)
        server.answer = nil
        #expect(await resolver(purchasing, server: server).restore() == .failed(.network))
        server.answer = answer(until: start + day, product: "retired")
        let hidden = FakePurchasing(restoreOutcome: .nothingToRestore, transactions: [retired])
        #expect(await resolver(hidden, server: server).restore() == .restored([retired]))
    }

    @Test func aPaymentInGraceStaysPremiumUntilTheGraceEnds() async throws {
        let until = start + 5 * day
        let grace = try #require(ServerEntitlement(json: [
            "active": true, "source": "store", "product_id": "single", "state": "grace", "expires_at": (start - day).timeIntervalSince1970 * 1000,
            "grace_until": until.timeIntervalSince1970 * 1000, "will_renew": true, "grant": NSNull(),
        ]))
        let resolver = resolver(server: FakeEntitlementServer(answer: nil), store: MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: grace, readAt: start))))
        clock.now = start + 4 * day
        let kept = await resolver.refresh()
        #expect(kept.isPremium && kept.state == .grace)
        clock.now = until
        #expect(await resolver.refresh().isPremium == false)
        let clock = clock
        let patient = EntitlementResolver(purchasing: FakePurchasing(), server: FakeEntitlementServer(answer: nil),
                                          store: MemoryEntitlementStore(EntitlementRecord(cache: EntitlementCache(entitlement: grace, readAt: start))),
                                          catalog: { catalog }, grace: day, now: { clock.now })
        clock.now = until + day - 1
        #expect(await patient.refresh().isPremium)
        clock.now = until + day
        #expect(await patient.refresh().isPremium == false)
    }

    @Test func anUnknownSourceOrGrantKindKeepsTheRestOfTheAnswer() throws {
        let read = try #require(ServerEntitlement(json: [
            "active": true, "source": "voucher", "product_id": "single", "state": "active", "expires_at": NSNull(), "will_renew": NSNull(),
            "grant": ["kind": "team", "reason": "r"],
        ]))
        #expect(read.active && read.source == nil && read.grant == nil && read.productID == "single")
    }

    @Test func aProductWithTwoPlansAnswersThePlanOnlyWhenItIsKnown() async {
        #expect(catalog.plan(productID: "premium") == nil)
        #expect(catalog.plan(productID: "single") == .annual)
        #expect(catalog.plan(productID: "premium", basePlan: "monthly") == .monthly)
        let server = FakeEntitlementServer(answer: answer(until: start + day, product: "premium"))
        #expect(await resolver(server: server).refresh().plan == nil)
        let known = FakePurchasing(storeEntitlement: StoreEntitlement(productID: "premium", expiresAt: nil, basePlan: "monthly"))
        #expect(await resolver(known, server: server).refresh().plan == .monthly)
    }

    @Test func aPassBoughtWhileOneRunsAddsItsDaysAndARefundTakesThemBack() {
        let first = transaction("a", product: "pass_30d")
        let second = transaction("b", product: "pass_30d", at: start + 10 * day)
        func end(_ passes: [StoreTransaction], at now: Date) -> Date? { StoreEntitlement.strongest(passes, catalog: catalog, now: now)?.expiresAt }
        #expect(end([second, first], at: start + 10 * day) == start + 60 * day)
        #expect(end([first, second, second], at: start + 10 * day) == start + 60 * day)
        #expect(end([first, transaction("b", product: "pass_30d", at: start + 10 * day, revoked: start + 11 * day)], at: start + 12 * day) == start + 30 * day)
        #expect(end([transaction("a", product: "pass_30d", revoked: start + 11 * day), second], at: start + 12 * day) == start + 40 * day)
        #expect(end([first, transaction("c", product: "pass_30d", at: start + 45 * day)], at: start + 46 * day) == start + 75 * day)
    }
}
