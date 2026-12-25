import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400
private let week = 7 * day
private let catalog = PurchaseCatalog(offerings: ["default": [
    .init(id: "$rc_annual", plan: .annual, ios: "annual"),
    .init(id: "pass", plan: .pass, ios: "pass"),
]])

private final class Moment: @unchecked Sendable {
    private let lock = NSLock()
    private var value = start

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private func server(_ active: Bool, _ state: EntitlementState, product: String? = "annual", expires: Date? = start.addingTimeInterval(day)) -> ServerEntitlement {
    ServerEntitlement(active: active, source: active ? .store : nil, productID: product, state: state, expiresAt: expires, willRenew: nil, grant: nil)
}

private struct Person {
    let moment = Moment()
    let purchasing = FakePurchasing()
    let server = FakeEntitlementServer(answer: nil)
    let store = MemoryEntitlementStore()
    let app = FakeAppEntitlement()
    let resolver: EntitlementResolver

    init(grace: TimeInterval = 0) {
        resolver = EntitlementResolver(purchasing: purchasing, server: server, store: store, catalog: { catalog }, app: app, grace: grace,
                                       now: { [moment] in moment.now })
    }
}

struct EntitlementGraceTests {
    @Test func theLastServerAnswerLastsForTheGraceWhenNothingCanBeRead() async {
        let person = Person(grace: week)
        person.server.answer = server(true, .active)
        await person.resolver.refresh()
        person.server.answer = nil
        person.moment.now = start.addingTimeInterval(day + week - 1)
        let late = await person.resolver.refresh()
        #expect(late.isPremium && late.state == .grace && late.expiresAt == start.addingTimeInterval(day))
        person.moment.now = start.addingTimeInterval(day + week)
        #expect(await person.resolver.refresh().isPremium == false)
    }

    @Test func withoutAGraceItEndsAfterTheWaitForTheRenewal() async {
        let person = Person()
        person.server.answer = server(true, .active)
        await person.resolver.refresh()
        person.server.answer = nil
        person.moment.now = start.addingTimeInterval(day + 29)
        #expect(await person.resolver.refresh().state == .active)
        person.moment.now = start.addingTimeInterval(day + 30)
        #expect(await person.resolver.refresh().isPremium == false)
    }

    @Test func anAnswerThatItEndedIsBelievedDuringTheGrace() async {
        let person = Person(grace: week)
        person.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start.addingTimeInterval(day))
        await person.resolver.refresh()
        person.purchasing.entitlement = nil
        person.server.answer = server(false, .expired)
        person.moment.now = start.addingTimeInterval(2 * day)
        let ended = await person.resolver.refresh()
        #expect(!ended.isPremium && ended.state == .expired)
    }

    @Test func theLastStoreAnswerLastsForTheGraceButNotAfterItWasTakenBack() async {
        let person = Person(grace: week)
        person.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start.addingTimeInterval(day))
        #expect(await person.resolver.refresh().state == .active)
        person.purchasing.entitlement = nil
        person.moment.now = start.addingTimeInterval(2 * day)
        let late = await person.resolver.refresh()
        #expect(late.isPremium && late.state == .grace && late.source == .local && late.plan == .annual)
        let refunded = Person(grace: week)
        refunded.purchasing.entitlement = StoreEntitlement(productID: "annual", expiresAt: start.addingTimeInterval(day))
        await refunded.resolver.refresh()
        refunded.purchasing.entitlement = nil
        #expect(await refunded.resolver.refresh().isPremium == false)
        refunded.moment.now = start.addingTimeInterval(2 * day)
        #expect(await refunded.resolver.refresh().isPremium == false)
    }
}

struct PassTests {
    private let length = PurchaseCatalog(offerings: ["default": [.init(id: "pass", plan: .pass, ios: "pass", passLength: PurchasePeriod(unit: .day, value: 30))]])

    @Test func thePassEndsFromThePurchaseTimeAndAnUnknownLengthIsUnknown() {
        #expect(length.end(productID: "pass", purchasedAt: start, expiresAt: nil) == .at(start.addingTimeInterval(30 * day)))
        #expect(length.end(productID: "pass", purchasedAt: nil, expiresAt: nil) == .unknown)
        #expect(catalog.end(productID: "pass", purchasedAt: start, expiresAt: nil) == .unknown)
        #expect(catalog.end(productID: "annual", purchasedAt: start, expiresAt: nil) == .never)
        #expect(catalog.end(productID: "pass", purchasedAt: start, expiresAt: start) == .at(start))
    }

    @Test func monthsAndWeeksAreCountedOnTheCalendar() {
        let january = Date(timeIntervalSince1970: 1_801_353_600)
        #expect(PurchasePeriod(unit: .month, value: 1).end(from: january) == Date(timeIntervalSince1970: 1_803_772_800))
        #expect(PurchasePeriod(unit: .week, value: 2).end(from: start) == start.addingTimeInterval(14 * day))
    }

    @Test func aPassWithNoEndFromTheServerIsNotPremiumAndTheStoreDecides() async {
        let person = Person(grace: week)
        person.server.answer = server(true, .active, product: "pass", expires: nil)
        let unknown = await person.resolver.refresh()
        #expect(!unknown.isPremium && unknown.state == .none)
        person.purchasing.entitlement = StoreEntitlement(productID: "pass", expiresAt: start.addingTimeInterval(day))
        let known = await person.resolver.refresh()
        #expect(known.isPremium && known.plan == .pass && known.expiresAt == start.addingTimeInterval(day))
        person.purchasing.entitlement = nil
        person.server.answer = nil
        person.moment.now = start.addingTimeInterval(day)
        #expect(await person.resolver.refresh().isPremium == false)
    }
}

struct AppEntitlementTests {
    @Test func theAppGrantIsUsedOnlyWhenNothingElseIsPremium() async {
        let person = Person()
        person.app.answer = .granted(reason: "family", until: start.addingTimeInterval(day))
        let granted = await person.resolver.refresh()
        #expect(granted.isPremium && granted.source == .grant && granted.expiresAt == start.addingTimeInterval(day))
        #expect(granted.grant == EntitlementGrant(kind: .app, reason: "family", until: start.addingTimeInterval(day), by: nil))
        await person.resolver.refresh()
        #expect(person.app.reads == 1)
        person.server.answer = server(true, .active)
        await person.resolver.refresh(force: true)
        #expect(person.resolver.current.source == .store && person.app.reads == 1)
    }

    @Test func theLastAppGrantIsKeptWhileTheAppCannotReadItAndUntilItEnds() async {
        let person = Person()
        person.app.answer = .granted(reason: "family", until: start.addingTimeInterval(day))
        await person.resolver.refresh()
        person.app.answer = .unavailable
        #expect(await person.resolver.refresh(force: true).isPremium)
        person.moment.now = start.addingTimeInterval(day)
        #expect(await person.resolver.refresh(force: true).isPremium == false)
        person.app.answer = .granted(reason: "family", until: nil)
        #expect(await person.resolver.refresh(force: true).isPremium)
        person.app.answer = .none
        #expect(await person.resolver.refresh(force: true).isPremium == false)
    }
}

struct PersonChangeTests {
    private let bought = StoreTransaction(store: .appStore, productID: "annual", originalID: "1", purchasedAt: start, environment: .sandbox, signed: "a")

    @Test func aChangedPersonLosesTheKeptAnswersButNotWhatWasNotSent() async {
        let person = Person()
        person.app.answer = .granted(reason: "family", until: nil)
        #expect(await person.resolver.refresh().isPremium)
        person.store.record.unsent = [bought]
        person.app.answer = .unavailable
        person.resolver.personChanged()
        #expect(await person.resolver.refresh().isPremium == false)
        #expect(person.store.record.app == nil && person.store.record.unsent == [bought])
    }

    @Test func thePurchasesOfTheStoreAreSentAgainForTheNextPerson() async {
        let person = Person()
        person.purchasing.transactions = [bought]
        person.server.answer = server(true, .active)
        await person.resolver.foreground()
        await person.resolver.foreground()
        #expect(person.server.sent.count == 1)
        person.resolver.personChanged()
        #expect(await person.resolver.foreground().source == .store)
        #expect(person.server.sent == [[bought], [bought]])
    }

    @Test func aStartedResolverReadsAgainByItself() async {
        let person = Person()
        person.server.answer = server(true, .active)
        let updates = person.resolver.updates
        person.resolver.start(foregrounds: AsyncStream { $0.finish() })
        #expect(await person.resolver.ready(timeout: .seconds(60))?.isPremium == true)
        person.server.answer = server(false, .none, product: nil, expires: nil)
        person.resolver.personChanged()
        for await answer in updates where !answer.isPremium { break }
        #expect(person.resolver.current.isPremium == false)
        person.resolver.stop()
    }

    @Test func aPassWithoutAnEndFromTheStoreIsNotPremium() async {
        let person = Person()
        person.purchasing.entitlement = StoreEntitlement(productID: "pass", expiresAt: nil)
        #expect(await person.resolver.refresh().isPremium == false)
    }
}
