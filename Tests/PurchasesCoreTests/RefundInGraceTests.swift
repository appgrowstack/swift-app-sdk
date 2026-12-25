import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let end = start.addingTimeInterval(3600)
private let catalog = PurchaseCatalog(offerings: ["default": [
    .init(id: "$rc_annual", plan: .annual, ios: "annual"),
    .init(id: "$rc_monthly", plan: .monthly, ios: "monthly"),
]])

private final class Moment: @unchecked Sendable {
    private let lock = NSLock()
    private var value = start

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private func period(_ product: String = "annual", id: String = "t1", from: Date = start, until: Date = end, refunded: Bool = false) -> StoreTransaction {
    StoreTransaction(store: .appStore, productID: product, originalID: id, purchasedAt: from, expiresAt: until, revokedAt: refunded ? end.addingTimeInterval(60) : nil,
                     environment: .production, signed: "jws")
}

private enum Known: CaseIterable {
    case onlyTheStore, theServerToo
}

private struct Device {
    let moment = Moment()
    let purchasing = FakePurchasing()
    let server = FakeEntitlementServer(answer: nil)
    let store = MemoryEntitlementStore()
    let resolver: EntitlementResolver

    init() {
        resolver = EntitlementResolver(purchasing: purchasing, server: server, store: store, catalog: { catalog }, now: { [moment] in moment.now })
    }

    static func inGrace(_ known: Known, owned: [StoreTransaction] = [period()]) async -> Device {
        let device = Device()
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: end)
        device.purchasing.transactions = owned
        if known == .theServerToo {
            device.server.answer = ServerEntitlement(active: true, source: .store, productID: "annual", state: .active, expiresAt: end, willRenew: true, grant: nil)
        }
        device.purchasing.latestTransactions = ["annual": period()]
        await device.resolver.foreground()
        device.purchasing.entitlement = nil
        device.purchasing.transactions = []
        device.server.answer = nil
        device.moment.now = end.addingTimeInterval(60)
        #expect(await device.resolver.foreground().state == .grace)
        return device
    }
}

struct RefundInGraceTests {
    @Test(arguments: Known.allCases) private func aRefundThatTheStoreKnowsEndsTheGrace(_ known: Known) async {
        let device = await Device.inGrace(known)
        device.purchasing.latestTransactions = ["annual": period(refunded: true)]
        let answer = await device.resolver.foreground()
        #expect(!answer.isPremium && answer.state == .revoked && answer.productID == "annual")
        #expect(device.resolver.nextCheck == end.addingTimeInterval(90))
        let launched = EntitlementResolver(purchasing: device.purchasing, server: device.server, store: device.store, catalog: { catalog },
                                           now: { [moment = device.moment] in moment.now })
        #expect(await launched.foreground().state == .revoked)
    }

    @Test(arguments: Known.allCases) private func aRefundThatArrivesAsATransactionEndsTheGrace(_ known: Known) async {
        let device = await Device.inGrace(known)
        device.purchasing.latestTransactions = [:]
        #expect(await device.resolver.record([period(refunded: true)]).state == .revoked)
        #expect(await device.resolver.foreground().state == .revoked)
    }

    @Test(arguments: Known.allCases) private func aPurchaseThatOnlyDisappearedKeepsTheGrace(_ known: Known) async {
        let device = await Device.inGrace(known)
        #expect(await device.resolver.foreground().state == .grace)
        device.purchasing.latestTransactions = [:]
        #expect(await device.resolver.foreground().state == .grace)
    }

    @Test(arguments: Known.allCases) private func theStoreIsAskedOnceForEachRead(_ known: Known) async {
        let device = await Device.inGrace(known)
        let before = device.purchasing.latestAsked
        await device.resolver.foreground()
        #expect(device.purchasing.latestAsked == before + ["annual"])
    }

    @Test(arguments: Known.allCases) private func aRefundOfAnotherPurchaseOfTheProductKeepsTheGrace(_ known: Known) async {
        let device = await Device.inGrace(known)
        let family = period(id: "family", from: start.addingTimeInterval(10), refunded: true)
        device.purchasing.latestTransactions = ["annual": family]
        #expect(await device.resolver.record([family]).state == .grace)
    }

    @Test(arguments: Known.allCases) private func aRefundKeepsTheGraceWhenThePersonHadTwoPurchasesOfTheProduct(_ known: Known) async {
        let device = await Device.inGrace(known, owned: [period(), period(id: "family")])
        device.purchasing.latestTransactions = ["annual": period(refunded: true)]
        #expect(await device.resolver.foreground().state == .grace)
    }

    @Test(arguments: Known.allCases) private func aLateRenewalAfterARefundIsFoundSoon(_ known: Known) async {
        let device = await Device.inGrace(known)
        #expect(await device.resolver.record([period(refunded: true)]).state == .revoked)
        #expect(device.resolver.nextCheck == end.addingTimeInterval(90))
        device.moment.now = end.addingTimeInterval(80)
        #expect(await device.resolver.foreground().state == .revoked)
        #expect(device.resolver.nextCheck == end.addingTimeInterval(90))
        device.moment.now = end.addingTimeInterval(90)
        await device.resolver.check()
        #expect(device.resolver.current.state == .revoked)
        #expect(device.resolver.nextCheck == end.addingTimeInterval(990))
        device.server.answer = ServerEntitlement(active: true, source: .store, productID: "annual", state: .active, expiresAt: end.addingTimeInterval(3600),
                                                 willRenew: true, grant: nil)
        device.moment.now = end.addingTimeInterval(990)
        await device.resolver.check()
        #expect(device.resolver.current.state == .active)
    }

    @Test(arguments: Known.allCases, [true, false]) private func aRefundThatWasReversedKeepsTheGrace(_ known: Known, _ isSent: Bool) async {
        let device = await Device.inGrace(known)
        device.purchasing.latestTransactions = [:]
        #expect(await device.resolver.record([period(refunded: true)]).state == .revoked)
        if isSent { device.store.record.unsent = [] }
        #expect(await device.resolver.record([period()]).state == .grace)
        #expect(await device.resolver.foreground().state == .grace)
    }

    @Test func aRefundOfThePeriodBeforeTheOneThatTheServerKnowsKeepsTheGrace() async {
        let device = Device()
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: end)
        device.purchasing.transactions = [period()]
        device.server.answer = ServerEntitlement(active: true, source: .store, productID: "annual", state: .active, expiresAt: end.addingTimeInterval(3600),
                                                 willRenew: true, grant: nil)
        await device.resolver.foreground()
        device.purchasing.entitlement = nil
        device.purchasing.transactions = []
        device.purchasing.latestTransactions = ["annual": period(refunded: true)]
        device.server.answer = nil
        device.moment.now = end.addingTimeInterval(3660)
        #expect(await device.resolver.foreground().state == .grace)
        #expect(await device.resolver.record([period(refunded: true)]).state == .grace)
    }

    @Test(arguments: Known.allCases) private func aRefundOfAnEarlierPeriodKeepsTheGrace(_ known: Known) async {
        let device = await Device.inGrace(known)
        let earlier = period(from: start.addingTimeInterval(-3600), until: start, refunded: true)
        #expect(await device.resolver.record([earlier]).state == .grace)
        device.purchasing.latestTransactions = ["annual": earlier]
        #expect(await device.resolver.foreground().state == .grace)
    }

    @Test(arguments: Known.allCases) private func aRefundOfAnotherProductKeepsTheGrace(_ known: Known) async {
        let device = await Device.inGrace(known)
        #expect(await device.resolver.record([period("monthly", refunded: true)]).state == .grace)
    }

    @Test(arguments: Known.allCases) private func aRenewalOnTheServerIsStrongerThanARefundOnTheDevice(_ known: Known) async {
        let device = await Device.inGrace(known)
        device.purchasing.latestTransactions = ["annual": period(refunded: true)]
        device.server.answer = ServerEntitlement(active: true, source: .store, productID: "annual", state: .active, expiresAt: end.addingTimeInterval(3600),
                                                 willRenew: true, grant: nil)
        #expect(await device.resolver.foreground().state == .active)
    }

    @Test(arguments: Known.allCases) private func aPurchaseAfterTheRefundIsPremium(_ known: Known) async {
        let device = await Device.inGrace(known)
        await device.resolver.record([period(refunded: true)])
        let again = period(from: end.addingTimeInterval(120), until: end.addingTimeInterval(3600))
        device.purchasing.latestTransactions = ["annual": again]
        device.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: again.expiresAt)
        device.purchasing.transactions = [again]
        #expect(await device.resolver.record([again]).isPremium)
        device.purchasing.entitlement = nil
        device.moment.now = end.addingTimeInterval(3660)
        #expect(await device.resolver.foreground().state == .grace)
    }
}
