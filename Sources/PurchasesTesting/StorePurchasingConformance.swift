import Foundation
import PurchasesCore

public final class StoreRecord: @unchecked Sendable {
    public enum Event: Sendable, Hashable {
        case opened(productID: String)
        case charged(productID: String)
        case settled(originalID: String)
        case replaced(originalID: String)
    }

    private let lock = NSLock()
    private var stored: [Event] = []
    private var delivery: (@Sendable (StoreTransaction) -> Void)?
    private var isHeld = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public var events: [Event] { lock.withLock { stored } }

    public func add(_ event: Event) { lock.withLock { stored.append(event) } }

    public func onDelivery(_ deliver: @escaping @Sendable (StoreTransaction) -> Void) { lock.withLock { delivery = deliver } }

    public func readyToAnswer() async {
        await withCheckedContinuation { continuation in
            let isReady = lock.withLock {
                if isHeld { waiting.append(continuation) }
                return !isHeld
            }
            if isReady { continuation.resume() }
        }
    }

    func deliver(_ transaction: StoreTransaction) { lock.withLock { delivery }?(transaction) }

    func hold() { lock.withLock { isHeld = true } }

    func release() {
        let released = lock.withLock {
            defer { waiting = [] }
            isHeld = false
            return waiting
        }
        released.forEach { $0.resume() }
    }

    var opened: Int { events.count { if case .opened = $0 { true } else { false } } }

    var charged: Int { events.count { if case .charged = $0 { true } else { false } } }

    func settled(_ transaction: StoreTransaction) -> Bool { events.contains(.settled(originalID: transaction.originalID)) }
}

public struct StoreScript: Sendable {
    public enum Answer: Sendable, Hashable {
        case buys(StoreTransaction)
        case cancels
        case waits(StoreTransaction)
        case fails(PurchaseFailure)
    }

    public struct Product: Sendable, Hashable {
        public let packageID: String
        public let productID: String
        public let basePlan: String?
        public let plan: PurchasePlan
        public let price: String
        public let amount: Int
        public let currencyCode: String
    }

    public let store: StoreName
    public let catalog: PurchaseCatalog
    public let now: Date
    public let owned: [StoreTransaction]
    public let answer: Answer
    public let record: StoreRecord

    public var products: [Product] {
        (catalog.packages("default") ?? []).enumerated().compactMap { index, entry in
            let productID = store == .appStore ? entry.ios : entry.android?.product
            let amount = (index + 1) * 1000
            return productID.map {
                Product(packageID: entry.id, productID: $0, basePlan: store == .appStore ? nil : entry.android?.basePlan, plan: entry.plan,
                        price: "¥\(amount)", amount: amount, currencyCode: "JPY")
            }
        }
    }

    public var purchased: StoreTransaction? {
        if case .buys(let transaction) = answer { transaction } else { nil }
    }
}

public struct StorePurchasingConformance: Sendable {
    public typealias Make = @Sendable (StoreScript) -> any StorePurchasing

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let day: TimeInterval = 86_400
    static let passDays = 30

    let store: StoreName
    let make: Make

    public init(store: StoreName, make: @escaping Make) {
        self.store = store
        self.make = make
    }

    public func violations() async -> [String] {
        var found: [String] = []
        found += await offerings()
        found += await nothingOwned()
        found += await owned()
        found += await purchases()
        found += await passes()
        found += await consumables()
        found += await productsOutsideTheCatalog()
        found += await updates()
        found += await settling()
        found += await pending()
        found += await lapsed()
        found += await grace()
        found += await buyingTwice()
        found += await changingThePlan()
        return found
    }

    static let catalog = offering(passLength: nil)

    static let knownPass = offering(passLength: PurchasePeriod(unit: .day, value: passDays))

    private static func offering(passLength: PurchasePeriod?) -> PurchaseCatalog {
        PurchaseCatalog(offerings: [
            "default": [
                .init(id: "$rc_annual", plan: .annual, ios: "app_annual", android: .init(product: "app_premium", basePlan: "annual")),
                .init(id: "$rc_monthly", plan: .monthly, ios: "app_monthly", android: .init(product: "app_premium_monthly", basePlan: "monthly")),
                .init(id: "pass_30d", plan: .pass, ios: "app_pass_30d", android: .init(product: "app_pass_30d"), passLength: passLength),
            ],
        ], entitlement: "premium")
    }

    static let seats = PurchaseCatalog(offerings: [
        "default": [.init(id: "seat", plan: .consumable, ios: "app_seat", android: .init(product: "app_seat"))],
    ], entitlement: "premium")

    static let twoPlans = PurchaseCatalog(offerings: [
        "default": [
            .init(id: "$rc_annual", plan: .annual, ios: "app_annual", android: .init(product: "app_premium", basePlan: "annual")),
            .init(id: "$rc_monthly", plan: .monthly, ios: "app_monthly", android: .init(product: "app_premium", basePlan: "monthly")),
        ],
    ], entitlement: "premium")

    private var annual: String { store == .appStore ? "app_annual" : "app_premium" }

    private func transaction(_ productID: String, _ id: String, boughtDaysAgo days: Double = 1, renews: Bool = true, endsIn left: Double = 300,
                             graceDays: Double? = nil, revoked: Bool = false, basePlan: String? = nil) -> StoreTransaction {
        func day(_ days: Double) -> Date { Self.now.addingTimeInterval(days * Self.day) }
        return StoreTransaction(store: store, productID: productID, originalID: id, purchasedAt: day(-days),
                                expiresAt: renews && store == .appStore ? day(left) : nil, graceUntil: graceDays.map(day),
                                revokedAt: revoked ? day(-0.5) : nil, environment: .sandbox, signed: store == .appStore ? "signed.\(id)" : id,
                                basePlan: basePlan)
    }

    private func purchasing(owned: [StoreTransaction] = [], answer: StoreScript.Answer = .cancels,
                            catalog: PurchaseCatalog = Self.knownPass, record: StoreRecord = StoreRecord()) -> any StorePurchasing {
        make(StoreScript(store: store, catalog: catalog, now: Self.now, owned: owned, answer: answer, record: record))
    }

    private func check(_ holds: Bool, _ name: String) -> [String] {
        holds ? [] : [name]
    }

    private func offerings() async -> [String] {
        let purchasing = purchasing()
        guard let offering = try? await purchasing.offering("default") else { return ["offering_is_read"] }
        let entries = Self.catalog.packages("default") ?? []
        let productIDs = entries.map { store == .appStore ? $0.ios : $0.android?.product }
        var missing: PurchaseFailure?
        do { _ = try await purchasing.offering("not_there") } catch { missing = error }
        return check(offering.packages.map(\.id) == entries.map(\.id), "offering_keeps_the_catalog_order")
            + check(offering.packages.map(\.plan) == entries.map(\.plan), "offering_carries_the_plans")
            + check(offering.packages.map { $0.productID } == productIDs, "offering_carries_the_products")
            + check(offering.packages.allSatisfy { !$0.price.isEmpty }, "offering_carries_the_prices")
            + check(offering.package("pass_30d")?.passLength == PurchasePeriod(unit: .day, value: Self.passDays), "offering_carries_the_pass_length")
            + check(missing == .productNotFound, "unknown_offering_is_not_found")
    }

    private func nothingOwned() async -> [String] {
        let purchasing = purchasing()
        return check(await purchasing.currentTransactions().isEmpty, "nothing_owned_has_no_transactions")
            + check(await purchasing.storeEntitlement() == nil, "nothing_owned_has_no_entitlement")
            + check(await purchasing.restore() == .nothingToRestore, "nothing_owned_has_nothing_to_restore")
    }

    private func owned() async -> [String] {
        let bought = transaction(annual, "owned-1")
        let purchasing = purchasing(owned: [bought])
        return carries(await purchasing.currentTransactions(), bought, "owned_transactions")
            + check(await purchasing.storeEntitlement()?.productID == annual, "owned_product_is_the_entitlement")
            + restored(await purchasing.restore(), bought)
    }

    private func restored(_ outcome: RestoreOutcome, _ bought: StoreTransaction) -> [String] {
        guard case .restored(let transactions) = outcome else { return ["owned_product_is_restored"] }
        return carries(transactions, bought, "restored_transactions")
    }

    private func carries(_ transactions: [StoreTransaction], _ bought: StoreTransaction, _ name: String) -> [String] {
        guard let found = transactions.first(where: { $0.productID == bought.productID }) else { return ["\(name)_are_returned"] }
        return check(found.originalID == bought.originalID, "\(name)_carry_the_original_id")
            + check(found.signed == bought.signed, "\(name)_carry_the_signed_value")
            + check(found.purchasedAt == bought.purchasedAt, "\(name)_carry_the_purchase_time")
            + check(found.store == store, "\(name)_carry_the_store")
    }

    private func purchases() async -> [String] {
        let bought = transaction(annual, "bought-1", boughtDaysAgo: 0)
        let buying = purchasing(answer: .buys(bought))
        var found: [String] = []
        if case .purchased(let transaction)? = await buy(buying) {
            found += carries([transaction], bought, "purchased_transaction")
        } else {
            found.append("purchase_returns_the_transaction")
        }
        found += carries(await buying.currentTransactions(), bought, "transactions_after_a_purchase")
        found += check(await buying.storeEntitlement()?.productID == annual, "purchase_is_the_entitlement")
        found += check(await buy(purchasing(answer: .cancels)) == .cancelled, "cancelled_purchase_is_cancelled")
        found += check(await buy(purchasing(answer: .waits(bought))) == .pending, "waiting_purchase_is_pending")
        found += check(await buy(purchasing(answer: .fails(.network))) == .failed(.network), "failed_purchase_keeps_the_reason")
        return found
    }

    private func buy(_ purchasing: any StorePurchasing) async -> PurchaseOutcome? {
        guard let package = try? await purchasing.offering("default").package("$rc_annual") else { return nil }
        return await purchasing.purchase(package, option: nil)
    }

    private func passes() async -> [String] {
        let current = transaction("app_pass_30d", "pass-1", boughtDaysAgo: 10, renews: false)
        let ended = transaction("app_pass_30d", "pass-2", boughtDaysAgo: 31, renews: false)
        let active = await purchasing(owned: [current]).storeEntitlement()
        let end = current.purchasedAt.addingTimeInterval(Double(Self.passDays) * Self.day)
        return check(active?.expiresAt == end, "pass_ends_after_its_length")
            + check(await purchasing(owned: [ended]).storeEntitlement() == nil, "ended_pass_is_not_an_entitlement")
            + check(await purchasing(owned: [ended]).restore() == .nothingToRestore, "ended_pass_is_not_restored")
            + check(await purchasing(owned: [current], catalog: Self.catalog).storeEntitlement() == nil, "pass_without_a_length_is_not_an_entitlement")
            + check(await purchasing(owned: [ended, transaction(annual, "owned-2")]).storeEntitlement()?.productID == annual,
                    "ended_pass_does_not_hide_a_subscription")
    }

    private func consumables() async -> [String] {
        let seats = purchasing(owned: [transaction("app_seat", "seat-1", renews: false)], catalog: Self.seats)
        return check(await seats.storeEntitlement() == nil, "consumable_is_not_an_entitlement")
    }

    private func productsOutsideTheCatalog() async -> [String] {
        let bought = transaction("another_product", "other-1")
        let other = purchasing(owned: [bought])
        return check(await other.storeEntitlement() == nil, "product_outside_the_catalog_is_not_an_entitlement")
            + check(await other.restore() == .restored([bought]), "product_outside_the_catalog_is_left_to_the_server")
    }

    private func updates() async -> [String] {
        let record = StoreRecord()
        let purchasing = purchasing(record: record)
        let updates = purchasing.transactionUpdates()
        let renewed = transaction(annual, "renewed-1", boughtDaysAgo: 0)
        record.deliver(renewed)
        guard let update = await first(updates) else { return ["update_is_passed_on"] }
        let isEarly = store == .appStore && record.settled(renewed)
        await purchasing.finish(update)
        return carries([update], renewed, "update") + check(!isEarly, "update_is_not_settled_before_it_is_kept")
            + check(record.settled(renewed), "update_is_settled")
    }

    private func first(_ updates: AsyncStream<StoreTransaction>) async -> StoreTransaction? {
        await withTaskGroup(of: StoreTransaction?.self) { group in
            group.addTask { await updates.first { _ in true } }
            group.addTask {
                try? await Task.sleep(for: .seconds(1))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    private func settling() async -> [String] {
        let record = StoreRecord()
        let bought = transaction(annual, "bought-2", boughtDaysAgo: 0)
        let purchasing = purchasing(answer: .buys(bought), record: record)
        guard case .purchased(let transaction)? = await buy(purchasing) else { return ["purchase_returns_the_transaction"] }
        let isEarly = store == .appStore && record.settled(bought)
        await purchasing.finish(transaction)
        return check(!isEarly, "purchase_is_not_settled_before_it_is_kept") + check(record.settled(bought), "purchase_is_settled")
    }

    private func pending() async -> [String] {
        let record = StoreRecord()
        let waiting = transaction(annual, "waiting-1", boughtDaysAgo: 0)
        let purchasing = purchasing(answer: .waits(waiting), record: record)
        _ = await buy(purchasing)
        return check(await purchasing.storeEntitlement() == nil, "waiting_purchase_is_not_an_entitlement")
            + check(await purchasing.currentTransactions().isEmpty, "waiting_purchase_is_not_a_transaction")
            + check(!record.settled(waiting), "waiting_purchase_is_not_settled")
    }

    private func lapsed() async -> [String] {
        guard store == .appStore else { return [] }
        let ended = purchasing(owned: [transaction(annual, "ended-1", boughtDaysAgo: 366, endsIn: -1)])
        let refunded = purchasing(owned: [transaction(annual, "refunded-1", revoked: true)])
        return check(await ended.storeEntitlement() == nil, "ended_subscription_is_not_an_entitlement")
            + check(await refunded.storeEntitlement() == nil, "refunded_purchase_is_not_an_entitlement")
    }

    private func grace() async -> [String] {
        let late = transaction(annual, "late-1", boughtDaysAgo: 366, endsIn: -1, graceDays: store == .appStore ? 5 : nil)
        let over = transaction(annual, "late-2", boughtDaysAgo: 372, endsIn: -6, graceDays: -1)
        let isOver = store == .appStore ? await purchasing(owned: [over]).storeEntitlement() == nil : true
        return check(await purchasing(owned: [late]).storeEntitlement()?.productID == annual, "payment_in_grace_is_an_entitlement")
            + check(isOver, "payment_after_its_grace_is_not_an_entitlement")
    }

    private func changingThePlan() async -> [String] {
        guard store == .playStore else { return [] }
        var found: [String] = []
        for (catalog, product) in [(Self.twoPlans, "app_premium"), (Self.knownPass, "app_premium_monthly")] {
            let record = StoreRecord()
            let owned = transaction(product, "monthly-1", basePlan: "monthly")
            let bought = transaction(annual, "annual-1", boughtDaysAgo: 0, basePlan: "annual")
            let buying = purchasing(owned: [owned], answer: .buys(bought), catalog: catalog, record: record)
            _ = await buy(buying)
            let left = await buying.currentTransactions().map(\.originalID)
            found += check(record.events.contains(.replaced(originalID: "monthly-1")) && left == ["annual-1"], "another_plan_replaces_the_subscription")
        }
        return Array(Set(found))
    }

    private func buyingTwice() async -> [String] {
        let record = StoreRecord()
        record.hold()
        let buying = purchasing(answer: .buys(transaction(annual, "bought-3", boughtDaysAgo: 0)), record: record)
        async let first = buy(buying)
        async let second = buy(buying)
        for _ in 0..<50 where record.opened < 2 { try? await Task.sleep(for: .milliseconds(2)) }
        record.release()
        _ = await (first, second)
        var found = check(record.opened == 1, "purchases_at_the_same_time_open_one_screen")
        for basePlan in store == .appStore ? [nil] : ["annual", nil] {
            let again = StoreRecord()
            let owned = transaction(annual, "owned-3", basePlan: basePlan)
            let bought = transaction(annual, "bought-4", boughtDaysAgo: 0, basePlan: basePlan)
            _ = await buy(purchasing(owned: [owned], answer: .buys(bought), catalog: Self.twoPlans, record: again))
            found += check(again.charged == 0, "same_plan_is_not_charged_again")
        }
        return Array(Set(found)).sorted()
    }
}
