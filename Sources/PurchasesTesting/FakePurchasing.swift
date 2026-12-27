import Foundation
import PurchasesCore

public final class FakePurchasing: StorePurchasing, @unchecked Sendable {
    public struct Purchase: Sendable, Hashable {
        public let package: PurchasePackage
        public let option: PurchaseOption?
    }

    private let lock = NSLock()
    private var storedOfferings: [OfferingID: PurchaseOffering]
    private var storedPurchaseOutcome: PurchaseOutcome?
    private var storedRestoreOutcome: RestoreOutcome
    private var storedTransactions: [StoreTransaction]
    private var storedUnfinished: [StoreTransaction] = []
    private var storedEntitlement: StoreEntitlement?
    private var storedAccountID: String?
    private var storedLatest: [String: StoreTransaction] = [:]
    private var storedLatestAsked: [String] = []
    private var storedPurchases: [Purchase] = []
    private var storedFinished: [StoreTransaction] = []
    private var storedRestores = 0
    private var storedOfferingsAsked: [OfferingID] = []
    private var storedBeforePurchase: @Sendable () async -> Void = {}
    private var storedOnFinish: @Sendable (StoreTransaction) -> Void = { _ in }
    private var continuations: [UUID: AsyncStream<StoreTransaction>.Continuation] = [:]

    public init(offerings: [PurchaseOffering] = [], purchaseOutcome: PurchaseOutcome? = nil, restoreOutcome: RestoreOutcome = .nothingToRestore,
                transactions: [StoreTransaction] = [], storeEntitlement: StoreEntitlement? = nil) {
        storedOfferings = Dictionary(offerings.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        storedPurchaseOutcome = purchaseOutcome
        storedRestoreOutcome = restoreOutcome
        storedTransactions = transactions
        storedEntitlement = storeEntitlement
    }

    public var offerings: [PurchaseOffering] {
        get { lock.withLock { Array(storedOfferings.values) } }
        set { lock.withLock { storedOfferings = Dictionary(newValue.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }) } }
    }

    public var purchaseOutcome: PurchaseOutcome? {
        get { lock.withLock { storedPurchaseOutcome } }
        set { lock.withLock { storedPurchaseOutcome = newValue } }
    }

    public var restoreOutcome: RestoreOutcome {
        get { lock.withLock { storedRestoreOutcome } }
        set { lock.withLock { storedRestoreOutcome = newValue } }
    }

    public var transactions: [StoreTransaction] {
        get { lock.withLock { storedTransactions } }
        set { lock.withLock { storedTransactions = newValue } }
    }

    public var unfinished: [StoreTransaction] {
        get { lock.withLock { storedUnfinished } }
        set { lock.withLock { storedUnfinished = newValue } }
    }

    public var entitlement: StoreEntitlement? {
        get { lock.withLock { storedEntitlement } }
        set { lock.withLock { storedEntitlement = newValue } }
    }

    public var latestTransactions: [String: StoreTransaction] {
        get { lock.withLock { storedLatest } }
        set { lock.withLock { storedLatest = newValue } }
    }

    public var accountID: String? {
        get { lock.withLock { storedAccountID } }
        set { lock.withLock { storedAccountID = newValue } }
    }

    public var beforePurchase: @Sendable () async -> Void {
        get { lock.withLock { storedBeforePurchase } }
        set { lock.withLock { storedBeforePurchase = newValue } }
    }

    public var onFinish: @Sendable (StoreTransaction) -> Void {
        get { lock.withLock { storedOnFinish } }
        set { lock.withLock { storedOnFinish = newValue } }
    }

    public var purchases: [Purchase] { lock.withLock { storedPurchases } }

    public var finished: [StoreTransaction] { lock.withLock { storedFinished } }

    public var latestAsked: [String] { lock.withLock { storedLatestAsked } }

    public var restores: Int { lock.withLock { storedRestores } }

    public var offeringsAsked: [OfferingID] { lock.withLock { storedOfferingsAsked } }

    public func emit(_ transaction: StoreTransaction) {
        let targets = lock.withLock { Array(continuations.values) }
        targets.forEach { $0.yield(transaction) }
    }

    public func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        let offering = lock.withLock {
            storedOfferingsAsked.append(id)
            return storedOfferings[id]
        }
        guard let offering, !offering.packages.isEmpty else { throw .productNotFound }
        return offering
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        let ready = lock.withLock {
            storedPurchases.append(Purchase(package: package, option: option))
            return storedBeforePurchase
        }
        await ready()
        return lock.withLock {
            if let storedPurchaseOutcome { return storedPurchaseOutcome }
            if let left = storedUnfinished.first(where: { $0.productID == package.productID }) { return .purchased(left) }
            let transaction = StoreTransaction(store: .appStore, productID: package.productID, originalID: "fake-\(storedPurchases.count)",
                                               purchasedAt: Date(), environment: .xcode, signed: "fake.\(package.productID).\(storedPurchases.count)")
            if package.plan == .consumable { storedUnfinished.append(transaction) }
            return .purchased(transaction)
        }
    }

    public func restore() async -> RestoreOutcome {
        lock.withLock {
            storedRestores += 1
            return storedRestoreOutcome
        }
    }

    public func currentTransactions() async -> [StoreTransaction] {
        transactions
    }

    public func unfinishedTransactions() async -> [StoreTransaction] {
        unfinished
    }

    public func latestTransaction(productID: String) async -> StoreTransaction? {
        lock.withLock {
            storedLatestAsked.append(productID)
            return storedLatest[productID]
        }
    }

    public func transactionUpdates() -> AsyncStream<StoreTransaction> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<StoreTransaction>.makeStream()
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) } }
        lock.withLock { continuations[id] = continuation }
        return stream
    }

    public func finish(_ transaction: StoreTransaction) async {
        let finishing = lock.withLock {
            storedFinished.append(transaction)
            storedUnfinished.removeAll { $0.originalID == transaction.originalID && $0.purchasedAt == transaction.purchasedAt }
            return storedOnFinish
        }
        finishing(transaction)
    }

    public func storeEntitlement() async -> StoreEntitlement? {
        entitlement
    }

    public func accountID() async -> String? {
        accountID
    }
}

public final class FakeAppEntitlement: AppEntitlementReading, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppEntitlement
    private var storedReads = 0

    public init(_ answer: AppEntitlement = .none) {
        stored = answer
    }

    public var answer: AppEntitlement {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    public var reads: Int { lock.withLock { storedReads } }

    public func appEntitlement() async -> AppEntitlement {
        lock.withLock {
            storedReads += 1
            return stored
        }
    }
}

public final class FakeEntitlementServer: EntitlementServer, @unchecked Sendable {
    private let lock = NSLock()
    private var storedAnswer: ServerEntitlement?
    private var storedReads = 0
    private var storedSent: [[StoreTransaction]] = []
    private var storedPerson: String?

    public init(answer: ServerEntitlement? = nil) {
        storedAnswer = answer
    }

    public var answer: ServerEntitlement? {
        get { lock.withLock { storedAnswer } }
        set { lock.withLock { storedAnswer = newValue } }
    }

    public var reads: Int { lock.withLock { storedReads } }

    public var sent: [[StoreTransaction]] { lock.withLock { storedSent } }

    public var person: String? {
        get { lock.withLock { storedPerson } }
        set { lock.withLock { storedPerson = newValue } }
    }

    public func read() async -> ServerEntitlement? {
        lock.withLock {
            storedReads += 1
            return storedAnswer
        }
    }

    public func send(_ asked: [StoreTransaction], person: String?, refreshing: [StoreTransaction]) async -> EntitlementSending {
        lock.withLock {
            guard let storedAnswer else { return EntitlementSending(answer: nil, unsent: asked + refreshing) }
            storedSent.append(asked + refreshing)
            return EntitlementSending(answer: storedAnswer)
        }
    }
}

public final class FakeEntitlementOverriding: EntitlementOverriding, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: EntitlementOverride?

    public init(_ value: EntitlementOverride? = nil) {
        stored = value
    }

    public var value: EntitlementOverride? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    public func entitlementOverride() -> EntitlementOverride? {
        value
    }
}
