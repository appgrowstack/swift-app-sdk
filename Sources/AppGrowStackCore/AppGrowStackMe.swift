import Foundation
import RulesCore

public struct AppGrowStackMeParts: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let segments = AppGrowStackMeParts(rawValue: 1 << 0)
    public static let price = AppGrowStackMeParts(rawValue: 1 << 1)
    public static let entitlement = AppGrowStackMeParts(rawValue: 1 << 2)
    public static let offerWindows = AppGrowStackMeParts(rawValue: 1 << 3)

    public static let all: AppGrowStackMeParts = [.segments, .price, .entitlement, .offerWindows]
}

public struct AppGrowStackMePart<Value: Sendable & Hashable & Codable>: Sendable, Hashable, Codable {
    public var value: Value
    public var readAt: Date

    public init(value: Value, readAt: Date) {
        self.value = value
        self.readAt = readAt
    }
}

public struct AppGrowStackSegments: Sendable, Hashable, Codable {
    public var ids: Set<String>
    public var computedAt: Date?

    public init(ids: Set<String>, computedAt: Date? = nil) {
        self.ids = ids
        self.computedAt = computedAt
    }

    init?(_ json: JSONValue?) {
        guard let object = json?.object, let ids = object["ids"]?.array else { return nil }
        self.init(ids: Set(ids.compactMap(\.string)), computedAt: object["computed_at"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) })
    }
}

public struct AppGrowStackPrice: Sendable, Hashable, Codable {
    public var tier: String?
    public var experiment: AppGrowStackPriceExperiment?

    public init(tier: String?, experiment: AppGrowStackPriceExperiment? = nil) {
        self.tier = tier
        self.experiment = experiment
    }

    init?(_ json: JSONValue?) {
        guard let object = json?.object else { return nil }
        let tier = object["tier"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        self.init(tier: tier, experiment: tier == nil ? nil : AppGrowStackPriceExperiment(object["experiment"]))
    }
}

public struct AppGrowStackMeSaved: Sendable, Hashable, Codable {
    public var segments: AppGrowStackMePart<AppGrowStackSegments>?
    public var price: AppGrowStackMePart<AppGrowStackPrice>?
    public var entitlement: AppGrowStackMePart<JSONValue>?
    public var offerWindows: AppGrowStackMePart<[JSONValue]>?

    public init(segments: AppGrowStackMePart<AppGrowStackSegments>? = nil, price: AppGrowStackMePart<AppGrowStackPrice>? = nil,
                entitlement: AppGrowStackMePart<JSONValue>? = nil, offerWindows: AppGrowStackMePart<[JSONValue]>? = nil) {
        self.segments = segments
        self.price = price
        self.entitlement = entitlement
        self.offerWindows = offerWindows
    }

    public static let freshFor: TimeInterval = 900

    public func isFresh(at now: Date) -> Bool {
        let readAts = [segments?.readAt, price?.readAt, entitlement?.readAt, offerWindows?.readAt]
        return readAts.allSatisfy { readAt in
            readAt.map { now >= $0 && now.timeIntervalSince($0) <= Self.freshFor } ?? false
        }
    }

    public mutating func settle(_ answer: AppGrowStackMeAnswer, at now: Date, keeping kept: AppGrowStackMeParts = []) {
        if !kept.contains(.segments), let value = answer.segments { segments = .init(value: value, readAt: now) }
        if !kept.contains(.price), let value = answer.price { price = .init(value: value, readAt: now) }
        if !kept.contains(.entitlement), let value = answer.entitlement { entitlement = .init(value: value, readAt: now) }
        if !kept.contains(.offerWindows), let value = answer.offerWindows { offerWindows = .init(value: value, readAt: now) }
    }

    mutating func forget(_ parts: AppGrowStackMeParts) {
        if parts.contains(.segments) { segments = nil }
        if parts.contains(.price) { price = nil }
        if parts.contains(.entitlement) { entitlement = nil }
        if parts.contains(.offerWindows) { offerWindows = nil }
    }
}

public struct AppGrowStackMeAnswer: Sendable, Hashable {
    public var segments: AppGrowStackSegments?
    public var price: AppGrowStackPrice?
    public var entitlement: JSONValue?
    public var offerWindows: [JSONValue]?

    public init?(json data: Data) {
        self.init(JSONValue.parse(data))
    }

    public init?(_ json: JSONValue?) {
        guard let object = json?.object else { return nil }
        segments = AppGrowStackSegments(object["segments"])
        price = AppGrowStackPrice(object["price"])
        entitlement = object["entitlement"].flatMap { $0.object == nil ? nil : $0 }
        offerWindows = object["offer_windows"]?.array
    }

    public var parts: AppGrowStackMeParts {
        var parts: AppGrowStackMeParts = []
        if segments != nil { parts.insert(.segments) }
        if price != nil { parts.insert(.price) }
        if entitlement != nil { parts.insert(.entitlement) }
        if offerWindows != nil { parts.insert(.offerWindows) }
        return parts
    }
}

public protocol AppGrowStackMeStore: Sendable {
    var saved: AppGrowStackMeSaved? { get nonmutating set }
}

public struct UserDefaultsAppGrowStackMeStore: AppGrowStackMeStore, @unchecked Sendable {
    public static let key = "appgrowstack.me"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var saved: AppGrowStackMeSaved? {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(AppGrowStackMeSaved.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key) }
    }
}

public final class MemoryAppGrowStackMeStore: AppGrowStackMeStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppGrowStackMeSaved?

    public init(saved: AppGrowStackMeSaved? = nil) { stored = saved }

    public var saved: AppGrowStackMeSaved? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

struct AppGrowStackMeReading: Sendable {
    let accepted: Bool
    let parts: AppGrowStackMeParts
    let person: String?
}

final class AppGrowStackMeState: @unchecked Sendable {
    typealias Reading = Task<AppGrowStackMeReading, Never>

    private let store: any AppGrowStackMeStore
    private let lock = NSLock()
    private var loaded: AppGrowStackMeSaved?
    private var reading: (id: UUID, task: Reading)?
    private var changedDuringReading: AppGrowStackMeParts = []
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    init(store: any AppGrowStackMeStore) {
        self.store = store
    }

    deinit {
        listeners.values.forEach { $0.finish() }
    }

    var saved: AppGrowStackMeSaved { lock.withLock { load() } }

    func shared(_ read: @escaping @Sendable () async -> AppGrowStackMeReading) -> Reading {
        lock.withLock { reading?.task ?? begin(read) }
    }

    func own(_ read: @escaping @Sendable () async -> AppGrowStackMeReading) async -> AppGrowStackMeReading {
        while true {
            let (task, isOwn) = lock.withLock { reading.map { ($0.task, false) } ?? (begin(read), true) }
            let result = await task.value
            if isOwn { return result }
        }
    }

    func settle(_ answer: AppGrowStackMeAnswer, at now: Date) {
        change { saved in saved.settle(answer, at: now, keeping: changedDuringReading) }
    }

    func replace(_ parts: AppGrowStackMeParts, _ body: (inout AppGrowStackMeSaved) -> Void) {
        change { saved in
            changedDuringReading.formUnion(parts)
            body(&saved)
        }
    }

    func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.listeners.removeValue(forKey: id) } }
        lock.withLock { listeners[id] = continuation }
        return stream
    }

    private func begin(_ read: @escaping @Sendable () async -> AppGrowStackMeReading) -> Reading {
        let id = UUID()
        changedDuringReading = []
        let task = Task { [weak self] in
            let result = await read()
            self?.finish(id)
            return result
        }
        reading = (id, task)
        return task
    }

    private func finish(_ id: UUID) {
        lock.withLock { if reading?.id == id { reading = nil } }
    }

    private func load() -> AppGrowStackMeSaved {
        if let loaded { return loaded }
        let saved = store.saved ?? AppGrowStackMeSaved()
        loaded = saved
        return saved
    }

    private func change(_ body: (inout AppGrowStackMeSaved) -> Void) {
        let listening: [AsyncStream<Void>.Continuation] = lock.withLock {
            let before = load()
            var after = before
            body(&after)
            guard after != before else { return [] }
            loaded = after
            store.saved = after
            return Array(listeners.values)
        }
        listening.forEach { $0.yield() }
    }
}

public struct AppGrowStackMe: Sendable {
    public static let path = "/v1/people/me"

    let stack: AppGrowStack

    public var saved: AppGrowStackMeSaved { stack.meState.saved }

    public var changes: AsyncStream<Void> { stack.meState.changes() }

    @discardableResult
    public func refresh(force: Bool = false) async -> AppGrowStackMeParts {
        if !force, saved.isFresh(at: stack.clock.now()) { return [] }
        while true {
            let reading = await stack.meState.shared { [stack] in await stack.readMe(ownerClaim: nil) }.value
            if reading.person == stack.personHeader { return reading.parts }
        }
    }

    public func put(entitlement: JSONValue) {
        let now = stack.clock.now()
        stack.meState.replace(.entitlement) { $0.entitlement = .init(value: entitlement, readAt: now) }
    }

    public func forget(_ parts: AppGrowStackMeParts = .all) {
        stack.meState.replace(parts) { $0.forget(parts) }
    }

    func claimOwner(token: String) async -> Bool {
        await stack.meState.own { [stack] in await stack.readMe(ownerClaim: token) }.accepted
    }
}

extension AppGrowStack {
    public var me: AppGrowStackMe { AppGrowStackMe(stack: self) }

    public var segments: Set<String> { me.saved.segments?.value.ids ?? [] }

    public var priceTier: String? { me.saved.price?.value.tier }

    public var priceExperiment: AppGrowStackPriceExperiment? { me.saved.price?.value.experiment }

    func readMe(ownerClaim: String?) async -> AppGrowStackMeReading {
        async let assigned = assignment()
        async let country = storefront()
        var request = request("GET", AppGrowStackMe.path, sdk: AppGrowStackSDK.name, version: AppGrowStackSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        if let assignment = await assigned { request.setValue(assignment.header, forHTTPHeaderField: "AppGrowStack-Assignment") }
        if let country = await country.flatMap(AppGrowStackStorefront.alpha2) {
            request.setValue(country, forHTTPHeaderField: "AppGrowStack-Storefront")
        }
        if let ownerClaim { request.setValue(ownerClaim, forHTTPHeaderField: "AppGrowStack-Owner-Claim") }
        let person = personHeader
        request.setValue(person, forHTTPHeaderField: Self.personHeaderName)
        let sentAt = clock.now()
        guard let (data, response) = try? await send(request), AppGrowStackAnswer(status: response.statusCode) == .accepted else {
            return AppGrowStackMeReading(accepted: false, parts: [], person: person)
        }
        guard var answer = AppGrowStackMeAnswer(json: data) else { return AppGrowStackMeReading(accepted: true, parts: [], person: person) }
        if person != personHeader { answer.entitlement = nil }
        meState.settle(answer, at: sentAt)
        return AppGrowStackMeReading(accepted: true, parts: answer.parts, person: person)
    }
}
