import Foundation

public enum EntitlementState: String, Sendable, Hashable, Codable, CaseIterable {
    case active, grace
    case billingRetry = "billing_retry"
    case expired, revoked, none
}

public enum EntitlementSource: String, Sendable, Hashable, Codable, CaseIterable {
    case store, grant, override, local
}

public struct EntitlementGrant: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case app, platform
    }

    public let kind: Kind
    public let reason: String
    public let until: Date?
    public let by: String?

    public init(kind: Kind, reason: String, until: Date?, by: String?) {
        self.kind = kind
        self.reason = reason
        self.until = until
        self.by = by
    }
}

public struct Entitlement: Sendable, Hashable, Codable {
    public let isPremium: Bool
    public let state: EntitlementState
    public let productID: String?
    public let plan: PurchasePlan?
    public let expiresAt: Date?
    public let willRenew: Bool?
    public let source: EntitlementSource
    public let grant: EntitlementGrant?
    public let checkedAt: Date?

    public init(isPremium: Bool, state: EntitlementState, productID: String? = nil, plan: PurchasePlan? = nil, expiresAt: Date? = nil,
                willRenew: Bool? = nil, source: EntitlementSource, grant: EntitlementGrant? = nil, checkedAt: Date? = nil) {
        self.isPremium = isPremium
        self.state = state
        self.productID = productID
        self.plan = plan
        self.expiresAt = expiresAt
        self.willRenew = willRenew
        self.source = source
        self.grant = grant
        self.checkedAt = checkedAt
    }

    public static let initial = Entitlement(isPremium: false, state: .none, source: .local)

    var inGrace: Entitlement {
        Entitlement(isPremium: true, state: .grace, productID: productID, plan: plan, expiresAt: expiresAt, willRenew: willRenew, source: source,
                    grant: grant, checkedAt: checkedAt)
    }
}

public struct ServerEntitlement: Sendable, Hashable, Codable {
    public enum Source: String, Sendable, Hashable, Codable {
        case store, grant
    }

    public let active: Bool
    public let source: Source?
    public let productID: String?
    public let basePlan: String?
    public let state: EntitlementState
    public let expiresAt: Date?
    public let graceUntil: Date?
    public let willRenew: Bool?
    public let grant: EntitlementGrant?

    public init(active: Bool, source: Source?, productID: String?, basePlan: String? = nil, state: EntitlementState, expiresAt: Date?, graceUntil: Date? = nil,
                willRenew: Bool?, grant: EntitlementGrant?) {
        self.active = active
        self.source = source
        self.productID = productID
        self.basePlan = basePlan
        self.state = state
        self.expiresAt = expiresAt
        self.graceUntil = graceUntil
        self.willRenew = willRenew
        self.grant = grant
    }

    public init?(json object: [String: Any]) {
        guard let active = object["active"] as? Bool,
              let state = (object["state"] as? String).flatMap(EntitlementState.init(rawValue:)) else { return nil }
        self.init(active: active, source: (object["source"] as? String).flatMap(Source.init(rawValue:)), productID: object["product_id"] as? String,
                  basePlan: object["base_plan"] as? String, state: state, expiresAt: Self.date(object["expires_at"]), graceUntil: Self.date(object["grace_until"]),
                  willRenew: object["will_renew"] as? Bool, grant: (object["grant"] as? [String: Any]).flatMap(Self.grant))
    }

    private static func grant(_ object: [String: Any]) -> EntitlementGrant? {
        guard let kind = (object["kind"] as? String).flatMap(EntitlementGrant.Kind.init(rawValue:)), let reason = object["reason"] as? String else {
            return nil
        }
        return EntitlementGrant(kind: kind, reason: reason, until: date(object["until"]), by: object["by"] as? String)
    }

    func hasEnded(at now: Date) -> Bool {
        guard active, let end = state == .grace ? graceUntil : expiresAt else { return false }
        return end <= now
    }

    public init?(json data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init(json: object)
    }

    static func date(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, !(value is Bool) else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue / 1000)
    }
}

public struct EntitlementCache: Sendable, Hashable, Codable {
    public let entitlement: ServerEntitlement
    public let readAt: Date

    public init(entitlement: ServerEntitlement, readAt: Date) {
        self.entitlement = entitlement
        self.readAt = readAt
    }
}

public enum AppEntitlement: Sendable, Hashable {
    case granted(reason: String, until: Date?)
    case none
    case unavailable
}

public protocol AppEntitlementReading: Sendable {
    func appEntitlement() async -> AppEntitlement
}

public struct AppEntitlementCache: Sendable, Hashable, Codable {
    public let grant: EntitlementGrant?
    public let readAt: Date

    public init(grant: EntitlementGrant?, readAt: Date) {
        self.grant = grant
        self.readAt = readAt
    }
}

public struct EntitlementOverride: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case premium, free, expired
    }

    public let kind: Kind
    public let productID: String?

    public init(kind: Kind, productID: String? = nil) {
        self.kind = kind
        self.productID = productID
    }
}

public protocol EntitlementOverriding: Sendable {
    func entitlementOverride() -> EntitlementOverride?
}

public struct EntitlementResolution: Sendable, Hashable {
    public let answer: Entitlement
    public let readsServer: Bool
    public let writesCache: Bool
}

public enum EntitlementRules {
    public static let cacheFreshFor: TimeInterval = 15 * 60

    static func isFresh(_ readAt: Date, now: Date) -> Bool {
        now >= readAt && now.timeIntervalSince(readAt) <= cacheFreshFor
    }

    static func isFresh(_ cache: EntitlementCache, now: Date) -> Bool {
        isFresh(cache.readAt, now: now) && !cache.entitlement.hasEnded(at: now)
    }

    public static func resolve(now: Date, override: EntitlementOverride?, overrideReadable: Bool, cache: EntitlementCache?,
                               server: ServerEntitlement?, store: StoreEntitlement?, plan catalogPlan: (String, String?) -> PurchasePlan?,
                               forceRead: Bool = false, grace: TimeInterval = 0, lastStore: StoreEntitlement? = nil) -> EntitlementResolution {
        if let override, overrideReadable {
            return EntitlementResolution(answer: fromOverride(override, plan: catalogPlan), readsServer: false, writesCache: false)
        }
        let fresh = !forceRead && cache.map { isFresh($0, now: now) } == true
        func plan(_ productID: String, _ basePlan: String?) -> PurchasePlan? {
            catalogPlan(productID, basePlan ?? [store, lastStore].compactMap(\.self).first { $0.productID == productID }?.basePlan)
        }
        let inGrace = { (end: Date) in end <= now && now < end.addingTimeInterval(grace) }
        var base: Entitlement?
        var unanswered = false
        var readsServer = false
        var writesCache = false
        if fresh, let cache {
            base = fromServer(cache.entitlement, readAt: cache.readAt, plan: plan)
        } else {
            readsServer = true
            if let server {
                base = fromServer(server, readAt: now, plan: plan)
                writesCache = true
            } else {
                unanswered = true
                if let cache {
                    let answer = fromServer(cache.entitlement, readAt: cache.readAt, plan: plan)
                    if let end = cache.entitlement.graceUntil ?? answer.expiresAt, end <= now {
                        if answer.isPremium, answer.source == .store, answer.plan?.needsKnownEnd != true, answer.willRenew != false, inGrace(end) { base = answer.inGrace }
                    } else {
                        base = answer
                    }
                }
            }
        }
        if let base, base.isPremium {
            return EntitlementResolution(answer: base, readsServer: readsServer, writesCache: writesCache)
        }
        if let store, let state = state(of: store, now: now, needsKnownEnd: plan(store.productID, store.basePlan)?.needsKnownEnd == true) {
            let answer = Entitlement(isPremium: true, state: state, productID: store.productID, plan: plan(store.productID, store.basePlan),
                                     expiresAt: store.expiresAt, source: .local, checkedAt: base?.checkedAt)
            return EntitlementResolution(answer: answer, readsServer: readsServer, writesCache: writesCache)
        }
        if let lastStore, let end = lastStore.end, inGrace(end), unanswered || base?.state == EntitlementState.none {
            let bought = plan(lastStore.productID, lastStore.basePlan)
            if bought?.needsKnownEnd != true {
                let answer = Entitlement(isPremium: true, state: .grace, productID: lastStore.productID, plan: bought, expiresAt: lastStore.expiresAt, source: .local,
                                         checkedAt: base?.checkedAt)
                return EntitlementResolution(answer: answer, readsServer: readsServer, writesCache: writesCache)
            }
        }
        return EntitlementResolution(answer: base ?? .initial, readsServer: readsServer, writesCache: writesCache)
    }

    private static func state(of store: StoreEntitlement, now: Date, needsKnownEnd: Bool) -> EntitlementState? {
        guard let end = store.expiresAt else { return needsKnownEnd ? nil : .active }
        if end > now { return .active }
        return store.graceUntil.map { $0 > now } == true ? .grace : nil
    }

    public static func granted(_ answer: Entitlement, by grant: EntitlementGrant?, now: Date) -> Entitlement {
        guard let grant, !answer.isPremium || answer.state == .grace, grant.until.map({ $0 > now }) ?? true else { return answer }
        return Entitlement(isPremium: true, state: .active, expiresAt: grant.until, source: .grant, grant: grant, checkedAt: answer.checkedAt)
    }

    static func fromOverride(_ override: EntitlementOverride, plan: (String, String?) -> PurchasePlan?) -> Entitlement {
        let productID = override.kind == .free ? nil : override.productID
        let state: EntitlementState = switch override.kind {
        case .premium: .active
        case .expired: .expired
        case .free: .none
        }
        return Entitlement(isPremium: override.kind == .premium, state: state, productID: productID, plan: productID.flatMap { plan($0, nil) },
                           source: .override)
    }

    static func fromServer(_ entitlement: ServerEntitlement, readAt: Date, plan: (String, String?) -> PurchasePlan?) -> Entitlement {
        let plan = entitlement.productID.flatMap { plan($0, entitlement.basePlan) }
        let endless = entitlement.active && entitlement.source != .grant && plan?.needsKnownEnd == true && entitlement.expiresAt == nil
        return Entitlement(isPremium: entitlement.active && !endless, state: endless ? .none : entitlement.state, productID: entitlement.productID,
                           plan: plan, expiresAt: entitlement.expiresAt, willRenew: entitlement.willRenew,
                           source: entitlement.source == .grant ? .grant : .store, grant: entitlement.source == .grant ? entitlement.grant : nil,
                           checkedAt: readAt)
    }
}
