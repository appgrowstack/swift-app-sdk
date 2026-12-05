import Foundation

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
    case whatsNew = "whats_new"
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
    let status: String
    let platforms: [String]
    let appVersion: [String: ResolvedVersionRange]?
    let channels: [String]
    let startsAt: Date?
    let endsAt: Date?
    let triggers: [CampaignTrigger]
    let audience: CampaignCondition?
    let limits: CampaignLimits
    let holdout: Double
    let values: [String: JSONValue]
    let textKey: String?
    let variants: [CampaignVariant]?
    let onTap: CampaignTap
    let placements: [String]
    let screenVariants: [CampaignScreenVariant]
    let autoAllocation: Bool
}

public struct CampaignScreenVariant: Sendable, Equatable {
    public let id: String
    public let screen: String
    public let weight: Int
}

public struct CampaignScreen: Sendable, Equatable, Hashable {
    public let id: String
    public let sha256: String
    public let kind: String
    public let minHost: String?
    public let fallback: String
    public let facts: [String]
    public let swipe: Bool
    public let bytes: Int?
    public let scriptSHA256: String?

    public init(id: String, sha256: String, kind: String, minHost: String? = nil, fallback: String = "app", facts: [String] = [],
                swipe: Bool = true, bytes: Int? = nil, scriptSHA256: String? = nil) {
        self.id = id
        self.sha256 = sha256
        self.kind = kind
        self.minHost = minHost
        self.fallback = fallback
        self.facts = facts
        self.swipe = swipe
        self.bytes = bytes
        self.scriptSHA256 = scriptSHA256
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

public struct CampaignVariant: Sendable, Equatable {
    public let id: String
    let values: [String: JSONValue]
    let textKey: String?
}

public struct CampaignAllocation: Sendable, Equatable {
    public let weights: [Int]
    public let policyVersion: Int
}

struct CampaignTrigger: Sendable, Equatable {
    let id: String
    let event: String
    let condition: CampaignCondition?
    let waitSeconds: Int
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
    let condition: CampaignCondition?
}

enum CampaignTap: Sendable, Equatable {
    case action(String, [String: CampaignValue])
    case link(URL)
    case none
}

public struct CampaignPolicy: Sendable, Equatable {
    public var maxPerSession: Int
    public var maxPerDay: Int
    public var cacheHours: Double
    public var globalHoldout: Bool

    public init(maxPerSession: Int = 1, maxPerDay: Int = 1, cacheHours: Double = 72, globalHoldout: Bool = false) {
        self.maxPerSession = maxPerSession
        self.maxPerDay = maxPerDay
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
    public let allocations: [String: CampaignAllocation]
    public let releases: [String: [CampaignRelease]]
    public let screens: [String: CampaignScreen]
    public let priceTiers: [CampaignPriceTier]
}

public struct CampaignRelease: Sendable, Equatable {
    public let version: CampaignVersion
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
