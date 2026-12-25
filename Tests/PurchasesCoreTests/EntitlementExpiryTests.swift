import Foundation
import PurchasesCore
import PurchasesTesting
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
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

    func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
}

private final class Log<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []

    var all: [Value] { lock.withLock { values } }

    func append(_ value: Value) { lock.withLock { values.append(value) } }
}

private struct Device {
    let moment = Moment()
    let purchasing = FakePurchasing()
    let server = FakeEntitlementServer(answer: nil)
    let app = FakeAppEntitlement()
    let store = MemoryEntitlementStore()
    let premiumChanges = Log<Bool>()
    let grace: TimeInterval
    private(set) var resolver: EntitlementResolver

    init(grace: TimeInterval = 0) {
        self.grace = grace
        resolver = Self.resolver(purchasing, server, store, app, grace, moment, premiumChanges)
    }

    mutating func launch() async {
        resolver = Self.resolver(purchasing, server, store, app, grace, moment, premiumChanges)
        await resolver.foreground()
    }

    private static func resolver(_ purchasing: FakePurchasing, _ server: FakeEntitlementServer, _ store: MemoryEntitlementStore, _ app: FakeAppEntitlement,
                                 _ grace: TimeInterval, _ moment: Moment, _ premiumChanges: Log<Bool>) -> EntitlementResolver {
        EntitlementResolver(purchasing: purchasing, server: server, store: store, catalog: { catalog }, app: app, grace: grace, now: { moment.now }, track: { event in
            if event.props["from"] != event.props["to"] { premiumChanges.append(event.props["to"] == .bool(true)) }
        })
    }

    func advance(to time: Date, wakes: Bool) async {
        while wakes, let due = resolver.nextCheck, due <= time {
            moment.now = max(moment.now, due)
            await resolver.check()
        }
        moment.now = time
    }

    func set(_ values: [String: Any]) {
        if let answer = values["server"] { server.answer = (answer as? [String: Any]).flatMap(Self.serverEntitlement) }
        if let store = values["store"] {
            purchasing.entitlement = (store as? [String: Any]).map { StoreEntitlement(productID: $0["product_id"] as! String, expiresAt: Self.date($0["expires_at"])) }
        }
        if let grant = values["app"] {
            app.answer = (grant as? [String: Any]).map { .granted(reason: "family", until: Self.date($0["until"])) } ?? .none
        }
    }

    private static func serverEntitlement(_ json: [String: Any]) -> ServerEntitlement? {
        ServerEntitlement(active: json["active"] as! Bool, source: json["source"] is String ? .store : nil, productID: json["product_id"] as? String,
                          state: EntitlementState(rawValue: json["state"] as! String)!, expiresAt: date(json["expires_at"]),
                          graceUntil: date(json["grace_until"]), willRenew: json["will_renew"] as? Bool, grant: nil)
    }

    static func date(_ seconds: Any?) -> Date? {
        (seconds as? NSNumber).map { start.addingTimeInterval($0.doubleValue) }
    }
}

struct EntitlementExpiryTests {
    static let names: [String] = (try? cases().compactMap { $0["name"] as? String }) ?? []

    private static func cases() throws -> [[String: Any]] {
        let file = casesDirectory.deletingLastPathComponent().appending(path: "Parity/entitlement-expiry.json")
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        return try #require(table?["cases"] as? [[String: Any]])
    }

    @Test func theTableIsRead() {
        #expect(Self.names.count >= 23)
    }

    @Test(arguments: names) func theTableSharedWithKotlin(_ name: String) async throws {
        let row = try #require(try Self.cases().first { $0["name"] as? String == name })
        var device = Device(grace: try #require(row["grace"] as? TimeInterval))
        for step in try #require(row["steps"] as? [[String: Any]]) {
            let at = try #require(step["at"] as? TimeInterval)
            await device.advance(to: start.addingTimeInterval(at), wakes: step["wakes"] as? Bool ?? true)
            device.set(step["set"] as? [String: Any] ?? [:])
            switch step["do"] as? String {
            case "foreground": await device.resolver.foreground()
            case "refresh": await device.resolver.refresh()
            case "force": await device.resolver.refresh(force: true)
            case "launch": await device.launch()
            default: break
            }
            guard let expected = step["expect"] as? [String: Any] else { continue }
            let answer = device.resolver.current
            #expect(answer.isPremium == expected["premium"] as? Bool, "\(at)")
            #expect(answer.state.rawValue == expected["state"] as? String, "\(at)")
            #expect(device.resolver.nextCheck == Device.date(expected["next_check"]), "\(at)")
            if let reads = expected["reads"] as? Int { #expect(device.server.reads == reads, "\(at)") }
            if let end = expected["expires_at"] { #expect(answer.expiresAt == Device.date(end), "\(at)") }
        }
        #expect(device.premiumChanges.all == row["premium_changes"] as? [Bool])
    }

    private func server(_ active: Bool, willRenew: Bool? = false) -> ServerEntitlement {
        ServerEntitlement(active: active, source: active ? .store : nil, productID: "annual", state: active ? .active : .expired,
                          expiresAt: start.addingTimeInterval(3600), willRenew: willRenew, grant: nil)
    }

    @Test func aStartedResolverEndsTheSubscriptionByItself() async {
        let device = Device()
        device.server.answer = server(true)
        let waits = Log<TimeInterval>()
        let updates = device.resolver.updates
        device.resolver.start(foregrounds: AsyncStream { $0.finish() }) { [moment = device.moment, answers = device.server, ended = server(false)] seconds in
            waits.append(seconds)
            moment.advance(seconds)
            if moment.now >= start.addingTimeInterval(3600) { answers.answer = ended }
        }
        for await answer in updates where !answer.isPremium { break }
        #expect(device.moment.now == start.addingTimeInterval(3600))
        #expect(waits.all == [900, 900, 900, 900])
        #expect(device.server.reads == 2)
        device.resolver.stop()
    }

    @Test func aClockThatWasMovedForwardIsSeenAtTheNextWait() async {
        let device = Device()
        device.server.answer = server(true)
        let waits = Log<TimeInterval>()
        let updates = device.resolver.updates
        device.resolver.start(foregrounds: AsyncStream { $0.finish() }) { [moment = device.moment, answers = device.server, ended = server(false)] seconds in
            waits.append(seconds)
            moment.advance(86_400)
            answers.answer = ended
        }
        for await answer in updates where !answer.isPremium { break }
        #expect(waits.all == [900])
        device.resolver.stop()
    }

    @Test func aClockThatWasMovedBackKeepsTheCheck() async {
        let device = Device()
        device.server.answer = server(true)
        await device.resolver.foreground()
        device.moment.advance(-3600)
        await device.resolver.check()
        #expect(device.server.reads == 1)
        #expect(device.resolver.nextCheck == start.addingTimeInterval(3600))
    }

    @Test func stopCancelsTheCheck() async {
        let device = Device()
        device.server.answer = server(true)
        let (events, event) = AsyncStream<String>.makeStream()
        device.resolver.start(foregrounds: AsyncStream { $0.finish() }) { _ in
            event.yield("waits")
            do {
                try await Task.sleep(for: .seconds(3600))
            } catch {
                event.yield("cancelled")
                throw error
            }
        }
        var seen: [String] = []
        for await next in events {
            seen.append(next)
            if next == "waits" { device.resolver.stop() } else { break }
        }
        #expect(seen == ["waits", "cancelled"])
        #expect(device.server.reads == 1)
    }

    @Test func thePremiumOfThePersonBeforeIsNotKeptWhileARenewalIsAwaited() async {
        let device = Device()
        device.server.person = "a"
        device.server.answer = server(true, willRenew: true)
        await device.resolver.foreground()
        device.server.person = "b"
        device.server.answer = server(false, willRenew: nil)
        device.moment.advance(3600)
        await device.resolver.check()
        #expect(device.resolver.current.isPremium == false)
        #expect(device.resolver.nextCheck == nil)
    }

    private func awaitingRenewal() async -> Device {
        let device = Device()
        device.server.answer = server(true, willRenew: true)
        await device.resolver.foreground()
        device.server.answer = server(false, willRenew: nil)
        device.moment.advance(3605)
        return device
    }

    private let old = StoreTransaction(store: .appStore, productID: "annual", originalID: "old", purchasedAt: start, environment: .production, signed: "old")

    @Test func aTransactionThatArrivesWhileARenewalIsAwaitedKeepsPremium() async {
        let device = await awaitingRenewal()
        #expect(await device.resolver.record([old]).isPremium)
        #expect(device.resolver.nextCheck == start.addingTimeInterval(3630))
    }

    @Test func aTransactionDoesNotKeepThePremiumOfThePersonBefore() async {
        let device = await awaitingRenewal()
        device.resolver.personChanged()
        #expect(await device.resolver.record([old]).isPremium == false)
        #expect(device.resolver.nextCheck == nil)
    }

    @Test func forgetDoesNotKeepPremiumWhileARenewalIsAwaited() async {
        let device = await awaitingRenewal()
        await device.resolver.forget()
        #expect(await device.resolver.refresh().isPremium == false)
        #expect(device.resolver.nextCheck == nil)
    }
}
