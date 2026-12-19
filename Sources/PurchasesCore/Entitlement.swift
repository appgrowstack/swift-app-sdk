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
}

public struct ServerEntitlement: Sendable, Hashable, Codable {
    public enum Source: String, Sendable, Hashable, Codable {
        case store, grant
    }

    public let active: Bool
    public let source: Source?
    public let productID: String?
    public let state: EntitlementState
    public let expiresAt: Date?
    public let willRenew: Bool?
    public let grant: EntitlementGrant?

    public init(active: Bool, source: Source?, productID: String?, state: EntitlementState, expiresAt: Date?, willRenew: Bool?,
                grant: EntitlementGrant?) {
        self.active = active
        self.source = source
        self.productID = productID
        self.state = state
        self.expiresAt = expiresAt
        self.willRenew = willRenew
        self.grant = grant
    }

    public init?(json object: [String: Any]) {
        guard let active = object["active"] as? Bool,
              let state = (object["state"] as? String).flatMap(EntitlementState.init(rawValue:)) else { return nil }
        let source = object["source"] as? String
        if source != nil, Source(rawValue: source!) == nil { return nil }
        var grant: EntitlementGrant?
        if let raw = object["grant"] as? [String: Any] {
            guard let kind = (raw["kind"] as? String).flatMap(EntitlementGrant.Kind.init(rawValue:)), let reason = raw["reason"] as? String else {
                return nil
            }
            grant = EntitlementGrant(kind: kind, reason: reason, until: Self.date(raw["until"]), by: raw["by"] as? String)
        }
        self.init(active: active, source: source.flatMap(Source.init(rawValue:)), productID: object["product_id"] as? String, state: state,
                  expiresAt: Self.date(object["expires_at"]), willRenew: object["will_renew"] as? Bool, grant: grant)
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

    public static func resolve(now: Date, override: EntitlementOverride?, overrideReadable: Bool, cache: EntitlementCache?,
                               server: ServerEntitlement?, store: StoreEntitlement?, plan: (String, String?) -> PurchasePlan?,
                               forceRead: Bool = false) -> EntitlementResolution {
        if let override, overrideReadable {
            return EntitlementResolution(answer: fromOverride(override, plan: plan), readsServer: false, writesCache: false)
        }
        let fresh = !forceRead && cache.map { now.timeIntervalSince($0.readAt) <= cacheFreshFor } == true
        var base: Entitlement?
        var readsServer = false
        var writesCache = false
        if fresh, let cache {
            base = fromServer(cache.entitlement, readAt: cache.readAt, plan: plan)
        } else {
            readsServer = true
            if let server {
                base = fromServer(server, readAt: now, plan: plan)
                writesCache = true
            } else if let cache, cache.entitlement.expiresAt.map({ $0 > now }) ?? true {
                base = fromServer(cache.entitlement, readAt: cache.readAt, plan: plan)
            }
        }
        if let base, base.isPremium {
            return EntitlementResolution(answer: base, readsServer: readsServer, writesCache: writesCache)
        }
        if let store, store.expiresAt.map({ $0 > now }) ?? true {
            let answer = Entitlement(isPremium: true, state: .active, productID: store.productID, plan: plan(store.productID, store.basePlan),
                                     expiresAt: store.expiresAt, source: .local, checkedAt: base?.checkedAt)
            return EntitlementResolution(answer: answer, readsServer: readsServer, writesCache: writesCache)
        }
        return EntitlementResolution(answer: base ?? .initial, readsServer: readsServer, writesCache: writesCache)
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
        Entitlement(isPremium: entitlement.active, state: entitlement.state, productID: entitlement.productID,
                    plan: entitlement.productID.flatMap { plan($0, nil) }, expiresAt: entitlement.expiresAt, willRenew: entitlement.willRenew,
                    source: entitlement.source == .grant ? .grant : .store, grant: entitlement.source == .grant ? entitlement.grant : nil,
                    checkedAt: readAt)
    }
}
