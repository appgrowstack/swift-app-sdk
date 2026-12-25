import ExperimentCore
import Foundation
import PurchasesCore
import RulesCore

public enum CampaignRejectReason: String, Sendable, Hashable, Codable, CaseIterable {
    case parseError = "parse_error"
    case schemaTooNew = "schema_too_new"
    case invalid
    case unknownPlacement = "unknown_placement"
    case unknownAction = "unknown_action"
    case unknownAsset = "unknown_asset"
    case unknownFact = "unknown_fact"
    case unknownOperator = "unknown_operator"
    case unknownTarget = "unknown_target"
    case missingValue = "missing_value"
    case unknownValue = "unknown_value"
    case typeMismatch = "type_mismatch"
    case unknownScreen = "unknown_screen"
    case badSignature = "bad_signature"
}

public enum CampaignType: String, Sendable, Hashable, Codable, CaseIterable {
    case trialOffer = "trial_offer"
    case reviewAsk = "review_ask"
    case crossPromo = "cross_promo"
    case survey
    case custom
    case screen
}

public struct Campaign: Sendable, Equatable {
    public let id: String
    public let type: CampaignType
    public let title: String
    public let priority: Int
    public let placement: String
    public let status: String
    let platforms: [String]
    let appVersion: [String: AppVersionRange]?
    let channels: [String]
    let startsAt: Date?
    let endsAt: Date?
    let triggers: [CampaignTrigger]
    let audience: RuleCondition?
    let limits: CampaignLimits
    let layer: String
    let holdout: ExperimentBuckets?
    let values: [String: JSONValue]
    let textKey: String?
    let onTap: CampaignTap
    public let placements: [String]
    let screen: CampaignScreenRef?
    var signalWhere: RuleCondition? = nil
    public internal(set) var paywall: CampaignPaywall? = nil
    public internal(set) var flow: ScreenFlow? = nil
}

public enum CampaignScreenRef: Sendable, Hashable {
    case id(String)
    case param(String)
}

public struct CampaignParams: Sendable {
    public enum Kind: Sendable, Hashable {
        case text
        case string
    }

    public let read: @Sendable (_ key: String, _ kind: Kind) -> String?
    public let expose: @Sendable (_ key: String) -> Void

    public init(read: @escaping @Sendable (_ key: String, _ kind: Kind) -> String?, expose: @escaping @Sendable (_ key: String) -> Void) {
        self.read = read
        self.expose = expose
    }

    public static let none = CampaignParams(read: { _, _ in nil }, expose: { _ in })

    static func key(_ value: JSONValue?) -> String? {
        guard let object = value?.object, object.count == 1, let key = object["param"]?.string, isKey(key) else { return nil }
        return key
    }

    static func isKey(_ key: String) -> Bool {
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        return (1...4).contains(parts.count) && parts.allSatisfy { part in
            (1...40).contains(part.count) && part.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
        }
    }
}

public struct CampaignScreen: Sendable, Equatable, Hashable {
    public let id: String
    public let sha256: String
    public let kind: String
    public let minHost: String?
    public let fallback: String
    public let facts: [String]
    public let swipe: Bool
    public let presentation: String
    public let bytes: Int?
    public let scriptSHA256: String?
    public let close: String?
    public let dismissAfterSeconds: Int?
    public let surface: ScreenSurfaceSpec?

    public init(id: String, sha256: String, kind: String, minHost: String? = nil, fallback: String = "skip", facts: [String] = [],
                swipe: Bool = true, presentation: String = "full", bytes: Int? = nil, scriptSHA256: String? = nil, close: String? = nil,
                dismissAfterSeconds: Int? = nil, surface: ScreenSurfaceSpec? = nil) {
        self.id = id
        self.sha256 = sha256
        self.kind = kind
        self.minHost = minHost
        self.fallback = fallback
        self.facts = facts
        self.swipe = swipe
        self.presentation = presentation
        self.bytes = bytes
        self.scriptSHA256 = scriptSHA256
        self.close = close
        self.dismissAfterSeconds = dismissAfterSeconds
        self.surface = surface
    }

    public var isPopup: Bool {
        switch kind {
        case "card": false
        case "banner": presentation == "overlay"
        default: true
        }
    }
}

public struct CampaignPriceTier: Sendable, Equatable, Hashable {
    public let id: String
    public let offering: String
    public let isDefault: Bool

    public init(id: String, offering: String, isDefault: Bool = false) {
        self.id = id
        self.offering = offering
        self.isDefault = isDefault
    }
}

struct CampaignTrigger: Sendable, Equatable {
    let id: String
    let event: String
    let condition: RuleCondition?
    let waitSeconds: Int
    var whereJSON: JSONValue = .null
    var count: CampaignTriggerCount? = nil
    var delaySeconds: Int = 0
}

struct CampaignTriggerCount: Sendable, Equatable {
    enum Op: String, Sendable, CaseIterable { case eq, gte, lte }

    let op: Op
    let value: Int
    let withinDays: Int?

    func passes(_ got: Int) -> Bool {
        switch op {
        case .eq: got == value
        case .gte: got >= value
        case .lte: got <= value
        }
    }
}

struct CampaignLimits: Sendable, Equatable {
    let maxShown: Int
    let maxPerAppVersion: Int?
    let minHoursBetween: Double
    let afterDismissDays: Double
    let afterActionDays: Double?
    let notAfterInLaunch: [CampaignLaunchEvent]
}

struct CampaignLaunchEvent: Sendable, Equatable {
    let event: String
    let condition: RuleCondition?
}

enum CampaignTap: Sendable, Equatable {
    case action(String, [String: CampaignValue])
    case link(URL)
    case none
}

public struct CampaignPolicy: Sendable, Equatable {
    public var maxPerSession: Int
    public var maxPerDay: Int
    public var minMinutesBetween: Int
    public var cacheHours: Double
    public var globalHoldout: Bool

    public init(maxPerSession: Int = 1, maxPerDay: Int = 1, minMinutesBetween: Int = 10, cacheHours: Double = 72,
                globalHoldout: Bool = false) {
        self.maxPerSession = maxPerSession
        self.maxPerDay = maxPerDay
        self.minMinutesBetween = minMinutesBetween
        self.cacheHours = cacheHours
        self.globalHoldout = globalHoldout
    }
}

public struct CampaignTarget: Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let appStoreID: String?
    public let playPackage: String?

    public init(id: String, name: String, appStoreID: String? = nil, playPackage: String? = nil) {
        self.id = id
        self.name = name
        self.appStoreID = appStoreID
        self.playPackage = playPackage
    }
}

public struct CampaignSet: Sendable, Equatable {
    public let project: String
    public let version: Int
    public let policy: CampaignPolicy
    public let targets: [String: CampaignTarget]
    public let campaigns: [Campaign]
    public let releases: [String: [CampaignRelease]]
    public let screens: [String: CampaignScreen]
    public let priceTiers: [CampaignPriceTier]
    public var catalog: PurchaseCatalog = .empty
    public var legal: CampaignLegal? = nil
    public var placements: [String: PaywallGate] = [:]
    public var offers: [CampaignTimedOffer] = []

    public func fallbackGate(_ placement: String) -> PaywallGate {
        placements[placement] ?? .none
    }

    public func offer(_ id: String) -> CampaignTimedOffer? {
        offers.first { $0.id == id }
    }
}

public struct CampaignLegal: Sendable, Hashable {
    public let terms: URL
    public let privacy: URL

    public init(terms: URL, privacy: URL) {
        self.terms = terms
        self.privacy = privacy
    }
}

public struct CampaignRelease: Sendable, Equatable {
    public let version: AppVersion
    public let releasedAt: Date
    public let halted: Bool
}

enum CampaignTime {
    static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
