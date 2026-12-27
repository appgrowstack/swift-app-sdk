import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let catalog = PurchaseCatalog(offerings: [
    "seats": [.init(id: "seat", plan: .consumable, ios: "seat", android: .init(product: "seat"))],
    "default": [.init(id: "lifetime", plan: .lifetime, ios: "lifetime", android: .init(product: "lifetime"))],
])
private let seat = PurchasePackage(id: "seat", offering: "seats", productID: "seat", plan: .consumable, price: "¥3,000")
private let none = ServerEntitlement(active: false, source: nil, productID: nil, state: .none, expiresAt: nil, willRenew: nil, grant: nil)

private final class PersonServer: EntitlementServer, @unchecked Sendable {
    private let lock = NSLock()
    private var storedPerson: String?
    private var storedReachable = true
    private var storedRefuses = false
    private var storedReason = "bad_signature"
    private var storedSent: [[String]] = []

    var person: String? {
        get { lock.withLock { storedPerson } }
        set { lock.withLock { storedPerson = newValue } }
    }

    var isReachable: Bool {
        get { lock.withLock { storedReachable } }
        set { lock.withLock { storedReachable = newValue } }
    }

    var refuses: Bool {
        get { lock.withLock { storedRefuses } }
        set { lock.withLock { storedRefuses = newValue } }
    }

    var reason: String {
        get { lock.withLock { storedReason } }
        set { lock.withLock { storedReason = newValue } }
    }

    var sent: [String] { lock.withLock { storedSent.flatMap(\.self) } }

    func read() async -> ServerEntitlement? { isReachable ? none : nil }

    func send(_ asked: [StoreTransaction], person: String?, refreshing: [StoreTransaction]) async -> EntitlementSending {
        let all = asked + refreshing
        guard isReachable else { return EntitlementSending(answer: nil, unsent: all) }
        lock.withLock { storedSent.append(all.map(\.originalID)) }
        return EntitlementSending(answer: none, rejected: refuses ? all.map { RejectedTransaction(transaction: $0, reason: reason) } : [])
    }
}

struct ConsumablePurchaseTests {
    private let store = FakePurchasing()
    private let server = PersonServer()
    private let record = MemoryEntitlementStore()

    private func resolver() -> EntitlementResolver {
        EntitlementResolver(purchasing: store, server: server, store: record, catalog: { catalog }, now: { start })
    }

    private var finished: [String] { store.finished.map(\.originalID) }

    @Test func itIsBoughtAgainAndAgainAndNeverMakesThePersonPremium() async {
        let resolver = resolver()
        for _ in 0..<2 { _ = await resolver.purchase(seat) }
        #expect(server.sent == ["fake-1", "fake-2"])
        #expect(finished == ["fake-1", "fake-2"])
        #expect(!resolver.current.isPremium)
        await resolver.foreground()
        #expect(server.sent.count == 2)
    }

    @Test func aPurchaseThatWasNotSentIsFinishedOnlyAfterTheNextLaunchSentIt() async {
        server.isReachable = false
        _ = await resolver().purchase(seat)
        #expect(finished.isEmpty)
        server.isReachable = true
        await resolver().foreground()
        #expect(server.sent == ["fake-1"])
        #expect(finished == ["fake-1"])
    }

    @Test func buyingAgainSendsTheOneBeforeFirst() async {
        server.isReachable = false
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        server.isReachable = true
        let server = server
        store.beforePurchase = { #expect(server.sent == ["fake-1"]) }
        _ = await resolver.purchase(seat)
        #expect(finished == ["fake-1", "fake-2"])
    }

    @Test(arguments: [nil, "account-2"]) func aPurchaseOfASignedOutPersonIsSentForThePersonWhoSignsInOnTheSameAccount(_ nextAccount: String?) async {
        store.accountID = "account-1"
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        store.accountID = nextAccount ?? "account-1"
        server.person = "per_a"
        resolver.personChanged()
        await resolver.foreground()
        await resolver.foreground()
        #expect(server.sent == (nextAccount == nil ? ["fake-1", "fake-1"] : ["fake-1"]))
    }

    @Test func aPurchaseWaitingForAnotherPersonIsNeitherSentNorFinished() async {
        server.person = "per_a"
        server.isReachable = false
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        server.person = "per_b"
        server.isReachable = true
        resolver.personChanged()
        await resolver.foreground()
        #expect(server.sent.isEmpty)
        #expect(finished.isEmpty)
        server.person = "per_a"
        resolver.personChanged()
        await resolver.foreground()
        #expect(finished == ["fake-1"])
    }

    @Test func aPurchaseOfAnotherPersonIsNotTakenWhenTheStoreHandsItOverAgain() async throws {
        server.person = "per_a"
        server.isReachable = false
        _ = await resolver().purchase(seat)
        let bought = try #require(store.unfinished.first)
        server.person = "per_b"
        server.isReachable = true
        let next = resolver()
        await next.record([bought])
        #expect(await next.purchase(seat) == .failed(.alreadyOwned))
        store.restoreOutcome = .restored([bought])
        #expect(await next.restore() == .nothingToRestore)
        #expect(server.sent.isEmpty)
        #expect(finished.isEmpty)
        #expect(store.purchases.count == 1)
    }

    @Test func restoringDoesNotSendAnAcceptedPurchaseThatIsLeftInTheStore() async throws {
        server.person = "per_a"
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        let bought = try #require(store.finished.first)
        server.person = "per_b"
        resolver.personChanged()
        await resolver.foreground()
        store.restoreOutcome = .restored([bought])
        #expect(await resolver.restore() == .nothingToRestore)
        #expect(server.sent == ["fake-1"])
    }

    @Test func itIsNotBoughtAgainWhileTheOneBeforeCannotBeSent() async {
        server.isReachable = false
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        #expect(await resolver.purchase(seat) == .failed(.alreadyOwned))
        #expect(store.purchases.count == 1)
    }

    @Test func anAcceptedPurchaseThatWasNotFinishedIsFinishedWithoutSendingAgain() async throws {
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        store.unfinished = store.finished
        await resolver.foreground()
        #expect(server.sent == ["fake-1"])
        #expect(finished == ["fake-1", "fake-1"])
    }

    @Test func aPurchaseTheAppHasNoRecordOfIsSentAndFinished() async {
        _ = await store.purchase(seat, option: nil)
        await resolver().refresh()
        #expect(server.sent == ["fake-1"])
        #expect(finished == ["fake-1"])
    }

    @Test func aPurchaseOfASignedOutPersonIsSentEvenWhenAnotherPurchaseWasRefunded() async {
        let resolver = resolver()
        let lifetime = StoreTransaction(store: .appStore, productID: "lifetime", originalID: "life-1", purchasedAt: start, environment: .xcode, signed: "life")
        store.transactions = [lifetime]
        await resolver.record([lifetime])
        _ = await resolver.purchase(seat)
        store.transactions = []
        await resolver.foreground()
        server.person = "per_a"
        resolver.personChanged()
        await resolver.foreground()
        #expect(server.sent.filter { $0 == "fake-1" }.count == 2)
    }

    @Test(arguments: ["purchase_gone", "test_store"]) func aPurchaseRefusedForGoodIsFinishedAndCanBeBoughtAgain(_ reason: String) async {
        server.refuses = true
        server.reason = reason
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        #expect(finished == ["fake-1"])
        server.refuses = false
        _ = await resolver.purchase(seat)
        #expect(server.sent == ["fake-1", "fake-2"])
    }

    @Test func aRefusedPurchaseIsNotFinished() async {
        server.refuses = true
        let resolver = resolver()
        _ = await resolver.purchase(seat)
        await resolver.foreground()
        #expect(finished.isEmpty)
        #expect(server.sent == ["fake-1"])
    }
}
