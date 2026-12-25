import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private struct Scripted: StorePurchasing {
    enum Fault: CaseIterable {
        case none, noTransactions, unsigned, endlessPass, silentUpdates, neverSettles, settlesEarly, unlocksPending, unlocksEnded, unlocksRefunded
        case ignoresGrace, opensTwice, chargesAgain, settlesUpdatesEarly, endlessGrace, buysASecondSubscription
    }

    let base: FakePurchasing
    let script: StoreScript
    let fault: Fault
    let gate = Turnstile()

    init(_ script: StoreScript, fault: Fault) {
        self.script = script
        self.fault = fault
        let products = script.products.map {
            PurchasePackage(id: $0.packageID, offering: "default", productID: $0.productID, plan: $0.plan, price: $0.price,
                            passLength: script.catalog.passLength(productID: $0.productID))
        }
        let outcome: PurchaseOutcome = switch script.answer {
        case .buys(let bought): .purchased(bought)
        case .cancels: .cancelled
        case .waits: .pending
        case .fails(let failure): .failed(failure)
        }
        base = FakePurchasing(offerings: [PurchaseOffering(id: "default", packages: products)], purchaseOutcome: outcome, transactions: script.owned)
        if fault != .silentUpdates { script.record.onDelivery { [base] in
            if fault == .settlesUpdatesEarly { script.record.add(.settled(originalID: $0.originalID)) }
            base.emit($0)
        } }
    }

    func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering { try await base.offering(id) }

    func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        let entered = gate.enter()
        guard entered || fault == .opensTwice else { return .cancelled }
        defer { if entered { gate.leave() } }
        script.record.add(.opened(productID: package.productID))
        await script.record.readyToAnswer()
        let outcome = await base.purchase(package, option: option)
        if case .waits(let waiting) = script.answer, fault == .unlocksPending { base.transactions.append(waiting) }
        guard case .purchased(let bought) = outcome else { return outcome }
        if fault == .chargesAgain || !base.transactions.contains(where: { $0.productID == bought.productID }) {
            script.record.add(.charged(productID: bought.productID))
        }
        if script.store == .playStore, fault != .buysASecondSubscription, let old = base.transactions.first(where: { $0.productID != bought.productID || $0.basePlan != bought.basePlan }) {
            script.record.add(.replaced(originalID: old.originalID))
            base.transactions.removeAll { $0.originalID == old.originalID }
        }
        base.transactions.append(bought)
        if fault == .settlesEarly { script.record.add(.settled(originalID: bought.originalID)) }
        return outcome
    }

    func finish(_ transaction: StoreTransaction) async {
        if fault != .neverSettles { script.record.add(.settled(originalID: transaction.originalID)) }
    }

    func restore() async -> RestoreOutcome {
        if fault == .noTransactions { return .restored([]) }
        let owned = await currentTransactions()
        let isUnknown = owned.contains { !script.catalog.owns($0.productID) }
        return await storeEntitlement() == nil && !isUnknown ? .nothingToRestore : .restored(owned)
    }

    func currentTransactions() async -> [StoreTransaction] {
        switch fault {
        case .noTransactions: []
        case .unsigned: base.transactions.map {
            StoreTransaction(store: $0.store, productID: $0.productID, originalID: "", purchasedAt: $0.purchasedAt, environment: .sandbox, signed: "")
        }
        default: base.transactions
        }
    }

    func transactionUpdates() -> AsyncStream<StoreTransaction> { base.transactionUpdates() }

    func storeEntitlement() async -> StoreEntitlement? {
        if fault == .endlessPass { return base.transactions.first.map { StoreEntitlement(productID: $0.productID, expiresAt: $0.expiresAt) } }
        return StoreEntitlement.strongest(base.transactions.map(misread), catalog: script.catalog, now: script.now)
    }

    private func misread(_ read: StoreTransaction) -> StoreTransaction {
        StoreTransaction(store: read.store, productID: read.productID, originalID: read.originalID, purchasedAt: read.purchasedAt,
                         expiresAt: fault == .unlocksEnded && read.expiresAt != nil ? .distantFuture : read.expiresAt,
                         graceUntil: fault == .ignoresGrace ? nil : fault == .endlessGrace && read.graceUntil != nil ? .distantFuture : read.graceUntil, revokedAt: fault == .unlocksRefunded ? nil : read.revokedAt,
                         environment: read.environment, signed: read.signed, basePlan: read.basePlan)
    }
}

private final class Turnstile: @unchecked Sendable {
    private let lock = NSLock()
    private var isInside = false

    func enter() -> Bool {
        lock.withLock {
            defer { isInside = true }
            return !isInside
        }
    }

    func leave() { lock.withLock { isInside = false } }
}

struct ConformanceTests {
    private func violations(_ fault: Scripted.Fault, store: StoreName = .appStore) async -> [String] {
        await StorePurchasingConformance(store: store) { Scripted($0, fault: fault) }.violations()
    }

    @Test(arguments: [StoreName.appStore, .playStore]) func theFakeStorePasses(_ store: StoreName) async {
        #expect(await violations(.none, store: store) == [])
    }

    @Test(arguments: [
        (Scripted.Fault.silentUpdates, "update_is_passed_on"), (.neverSettles, "purchase_is_settled"), (.neverSettles, "update_is_settled"),
        (.settlesEarly, "purchase_is_not_settled_before_it_is_kept"), (.unlocksPending, "waiting_purchase_is_not_an_entitlement"),
        (.unlocksPending, "waiting_purchase_is_not_a_transaction"), (.unlocksEnded, "ended_subscription_is_not_an_entitlement"),
        (.unlocksRefunded, "refunded_purchase_is_not_an_entitlement"), (.ignoresGrace, "payment_in_grace_is_an_entitlement"),
        (.opensTwice, "purchases_at_the_same_time_open_one_screen"), (.chargesAgain, "same_plan_is_not_charged_again"),
        (.settlesUpdatesEarly, "update_is_not_settled_before_it_is_kept"), (.endlessGrace, "payment_after_its_grace_is_not_an_entitlement"),
    ])
    private func aBrokenStoreFails(_ fault: Scripted.Fault, _ violation: String) async {
        #expect(await violations(fault).contains(violation))
    }

    @Test func aStoreThatLeavesTwoSubscriptionsFails() async {
        #expect(await violations(.buysASecondSubscription, store: .playStore).contains("another_plan_replaces_the_subscription"))
    }

    @Test func aStoreThatReturnsNoTransactionsFails() async {
        let found = await violations(.noTransactions)
        #expect(found.contains("owned_transactions_are_returned"))
        #expect(found.contains("restored_transactions_are_returned"))
        #expect(found.contains("transactions_after_a_purchase_are_returned"))
    }

    @Test func aStoreThatReturnsEmptyTransactionsFails() async {
        let found = await violations(.unsigned)
        #expect(found.contains("owned_transactions_carry_the_original_id"))
        #expect(found.contains("owned_transactions_carry_the_signed_value"))
    }

    @Test func aStoreThatMakesAPassEndlessFails() async {
        let found = await violations(.endlessPass)
        #expect(found.contains("pass_ends_after_its_length"))
        #expect(found.contains("pass_without_a_length_is_not_an_entitlement"))
        #expect(found.contains("product_outside_the_catalog_is_not_an_entitlement"))
    }
}
