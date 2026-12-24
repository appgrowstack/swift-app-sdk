import AppEnvironment
import Foundation
import RulesCore

public struct DebugExportEntitlement: Sendable, Hashable {
    public struct Grant: Sendable, Hashable {
        public let kind: String
        public let reason: String
        public let until: Date?
        public let by: String?

        public init(kind: String, reason: String, until: Date?, by: String?) {
            self.kind = kind
            self.reason = reason
            self.until = until
            self.by = by
        }
    }

    public let isPremium: Bool
    public let state: String
    public let source: String
    public let productID: String?
    public let plan: String?
    public let expiresAt: Date?
    public let willRenew: Bool?
    public let checkedAt: Date?
    public let grant: Grant?

    public init(isPremium: Bool, state: String, source: String, productID: String?, plan: String?, expiresAt: Date?, willRenew: Bool?,
                checkedAt: Date?, grant: Grant?) {
        self.isPremium = isPremium
        self.state = state
        self.source = source
        self.productID = productID
        self.plan = plan
        self.expiresAt = expiresAt
        self.willRenew = willRenew
        self.checkedAt = checkedAt
        self.grant = grant
    }

    public static let none = DebugExportEntitlement(isPremium: false, state: "none", source: "local", productID: nil, plan: nil, expiresAt: nil,
                                                     willRenew: nil, checkedAt: nil, grant: nil)
}

public struct DebugExportSet: Sendable, Hashable {
    public enum Source: String, Sendable, Hashable {
        case network
        case notModified = "not_modified"
        case cache, bundled
    }

    public let version: Int
    public let source: Source
    public let fetchedAt: Date?
    public let publication: AppEnvironment.Value

    public init(version: Int, source: Source, fetchedAt: Date?, publication: AppEnvironment.Value) {
        self.version = version
        self.source = source
        self.fetchedAt = fetchedAt
        self.publication = publication
    }
}

public struct DebugOfferWindow: Sendable, Hashable, Identifiable {
    public enum State: String, Sendable, Hashable {
        case open, used, expired
    }

    public let id: String
    public let state: State
    public let startedAt: Date?
    public let endsAt: Date
    public let synced: Bool

    public init(id: String, state: State, startedAt: Date?, endsAt: Date, synced: Bool) {
        self.id = id
        self.state = state
        self.startedAt = startedAt
        self.endsAt = endsAt
        self.synced = synced
    }
}

public struct DebugExport: Sendable, Hashable {
    public var exportedAt: Date
    public var sdk: String
    public var environment: AppEnvironment
    public var appVersion: String
    public var build: String
    public var installID: String
    public var personID: String?
    public var device: String?
    public var marks: [String]
    public var segments: [String]
    public var priceTier: String?
    public var entitlement: DebugExportEntitlement
    public var set: DebugExportSet?
    public var overrides: DebugOverrides
    public var readsOverrides: Bool
    public var offers: [DebugOfferWindow]
    public var traces: [JSONValue]
    public var events: [DebugLoggedEvent]

    public init(exportedAt: Date, sdk: String, environment: AppEnvironment, appVersion: String, build: String, installID: String,
                personID: String?, device: String?, marks: [String], segments: [String], priceTier: String?,
                entitlement: DebugExportEntitlement, set: DebugExportSet?, overrides: DebugOverrides, readsOverrides: Bool,
                offers: [DebugOfferWindow], traces: [JSONValue], events: [DebugLoggedEvent]) {
        self.exportedAt = exportedAt
        self.sdk = sdk
        self.environment = environment
        self.appVersion = appVersion
        self.build = build
        self.installID = installID
        self.personID = personID
        self.device = device
        self.marks = marks
        self.segments = segments
        self.priceTier = priceTier
        self.entitlement = entitlement
        self.set = set
        self.overrides = overrides
        self.readsOverrides = readsOverrides
        self.offers = offers
        self.traces = traces
        self.events = events
    }

    public func json(timeZone: TimeZone = .current) -> JSONValue {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        func time(_ date: Date?) -> JSONValue { date.map { .string(formatter.string(from: $0)) } ?? .null }
        let grant: JSONValue = entitlement.grant.map {
            .object(["kind": .string($0.kind), "reason": .string($0.reason), "until": time($0.until), "by": .string($0.by)])
        } ?? .null
        let override: JSONValue = overrides.entitlement.map {
            .object(["kind": .string($0.kind.rawValue), "product_id": .string($0.productID)])
        } ?? .null
        return .object([
            "exported_at": time(exportedAt),
            "sdk": .string(sdk),
            "build": .object([
                "environment": .string(environment.value.rawValue), "reason": .string(environment.reason.rawValue),
                "app_version": .string(appVersion), "build": .string(build),
            ]),
            "ids": .object(["install_id": .string(installID), "person_id": .string(personID), "device": .string(device)]),
            "marks": .array(marks.filter(DebugVisibility.marks.contains).sorted().map(JSONValue.string)),
            "segments": .array(Array(segments.sorted().prefix(100)).map(JSONValue.string)),
            "price_tier": .string(priceTier),
            "entitlement": .object([
                "is_premium": .bool(entitlement.isPremium), "state": .string(entitlement.state), "source": .string(entitlement.source),
                "product_id": .string(entitlement.productID), "plan": .string(entitlement.plan), "expires_at": time(entitlement.expiresAt),
                "will_renew": entitlement.willRenew.map(JSONValue.bool) ?? .null, "checked_at": time(entitlement.checkedAt), "grant": grant,
            ]),
            "set": set.map {
                .object(["version": .int($0.version), "source": .string($0.source.rawValue), "fetched_at": time($0.fetchedAt),
                         "publication": .string($0.publication.rawValue)])
            } ?? .null,
            "overrides": .object([
                "read": .bool(readsOverrides), "entitlement": override, "purchase_simulation": .bool(overrides.purchaseSimulation),
                "clock_offset_s": .int(overrides.clockOffset), "experiments": .object(overrides.experiments.mapValues(JSONValue.string)),
                "source": overrides.source.map { .string($0.name) } ?? .null,
            ]),
            "offers": .array(offers.prefix(10).map {
                .object(["id": .string($0.id), "state": .string($0.state.rawValue), "ends_at": time($0.endsAt), "synced": .bool($0.synced)])
            }),
            "traces": .array(Array(traces.prefix(DebugRecords.traceCapacity))),
            "events": .array(events.prefix(DebugRecords.eventCapacity).map {
                .object(["name": .string($0.name), "at": time($0.at), "props": .object($0.props), "debug": .bool($0.debug)])
            }),
        ])
    }

    public func text(timeZone: TimeZone = .current) -> String {
        json(timeZone: timeZone).prettyText
    }
}
