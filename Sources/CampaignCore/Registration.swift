import Foundation

public enum CampaignFieldType: String, Sendable, Codable, CaseIterable {
    case text
    case image
    case int
    case bool
    case string
}

public struct CampaignField: Sendable, Hashable {
    public var type: CampaignFieldType
    public var required: Bool
    public var maxChars: Int?

    public init(_ type: CampaignFieldType, required: Bool, maxChars: Int? = nil) {
        self.type = type
        self.required = required
        self.maxChars = maxChars
    }

    public static func text(required: Bool = true, maxChars: Int? = nil) -> Self { .init(.text, required: required, maxChars: maxChars) }
    public static func image(required: Bool = false) -> Self { .init(.image, required: required) }
    public static func int(required: Bool = false) -> Self { .init(.int, required: required) }
    public static func bool(required: Bool = false) -> Self { .init(.bool, required: required) }
    public static func string(required: Bool = false) -> Self { .init(.string, required: required) }
}

public enum CampaignPlacementKind: String, Sendable, Codable {
    case modal
    case sheet
    case system
}

public protocol CampaignPlacement {
    associatedtype Values: Decodable & Sendable
    static var name: String { get }
    static var kind: CampaignPlacementKind { get }
    static var fields: [String: CampaignField] { get }
}

extension CampaignPlacement {
    public static var kind: CampaignPlacementKind { .modal }
}

public struct CampaignPlacementSpec: Sendable, Hashable {
    public var name: String
    public var kind: CampaignPlacementKind
    public var fields: [String: CampaignField]

    public init(name: String, kind: CampaignPlacementKind = .modal, fields: [String: CampaignField]) {
        self.name = name
        self.kind = kind
        self.fields = fields
    }

    public init<P: CampaignPlacement>(_ placement: P.Type) {
        self.init(name: P.name, kind: P.kind, fields: P.fields)
    }
}

public enum CampaignFactType: String, Sendable, Codable {
    case bool, int, number, string
}

public enum CampaignFactSource: String, Sendable, Codable {
    case device
    case server
}

public struct CampaignFact: Sendable {
    public let name: String
    public let type: CampaignFactType
    public let source: CampaignFactSource
    public let read: @Sendable () async throws -> CampaignValue?

    public init(name: String, type: CampaignFactType, source: CampaignFactSource,
                read: @escaping @Sendable () async throws -> CampaignValue?) {
        self.name = name
        self.type = type
        self.source = source
        self.read = read
    }

    public static func device(_ name: String, _ type: CampaignFactType,
                              _ read: @escaping @Sendable () async throws -> CampaignValue?) -> Self {
        .init(name: name, type: type, source: .device, read: read)
    }

    public static func server(_ name: String, _ type: CampaignFactType,
                              _ read: @escaping @Sendable () async throws -> CampaignValue?) -> Self {
        .init(name: name, type: type, source: .server, read: read)
    }
}

public enum CampaignArgumentType: String, Sendable, Codable {
    case string, int, number, bool
}

public struct CampaignArgument: Sendable, Hashable {
    public var type: CampaignArgumentType
    public var required: Bool

    public init(_ type: CampaignArgumentType, required: Bool) {
        self.type = type
        self.required = required
    }
}

public struct CampaignActionRequest: Sendable {
    public let campaign: String
    public let setVersion: Int
    public let trigger: String
    public let event: CampaignObservedEvent
    public let arguments: [String: CampaignValue]
    public let target: CampaignTarget?

    public init(campaign: String, setVersion: Int, trigger: String, event: CampaignObservedEvent,
                arguments: [String: CampaignValue], target: CampaignTarget? = nil) {
        self.campaign = campaign
        self.setVersion = setVersion
        self.trigger = trigger
        self.event = event
        self.arguments = arguments
        self.target = target
    }
}

public enum CampaignActionResult: String, Sendable {
    case completed, failed, cancelled
}

public struct CampaignAction: Sendable {
    public let name: String
    public let arguments: [String: CampaignArgument]
    public let run: @MainActor @Sendable (CampaignActionRequest) async -> CampaignActionResult

    public init(_ name: String, arguments: [String: CampaignArgument] = [:],
                run: @escaping @MainActor @Sendable (CampaignActionRequest) async -> CampaignActionResult) {
        self.name = name
        self.arguments = arguments
        self.run = run
    }
}

public struct CampaignRegistry: Sendable, Equatable {
    public struct FactSpec: Sendable, Hashable {
        public var type: CampaignFactType
        public var source: CampaignFactSource
    }

    public var placements: [String: CampaignPlacementSpec]
    public var actions: [String: [String: CampaignArgument]]
    public var facts: [String: FactSpec]
    public var assets: Set<String>

    public init(placements: [CampaignPlacementSpec], actions: [String: [String: CampaignArgument]],
                facts: [String: FactSpec], assets: Set<String>) {
        self.placements = Dictionary(placements.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        self.actions = actions
        self.facts = facts
        self.assets = assets
    }

    public static let sdkFacts: [String: FactSpec] = [
        "platform": .init(type: .string, source: .device),
        "app_version": .init(type: .string, source: .device),
        "build": .init(type: .string, source: .device),
        "channel": .init(type: .string, source: .device),
        "lang": .init(type: .string, source: .device),
        "region": .init(type: .string, source: .device),
        "days_since_first_seen": .init(type: .int, source: .device),
        "session_seconds": .init(type: .int, source: .device),
        "version_age_days": .init(type: .int, source: .device),
        "acq_channel": .init(type: .string, source: .device),
        "acq_kind": .init(type: .string, source: .device),
        "acq_campaign": .init(type: .string, source: .device),
        "acq_matched_by": .init(type: .string, source: .device),
        "acq_route": .init(type: .string, source: .device),
        "last_link_channel": .init(type: .string, source: .device),
        "last_link_route": .init(type: .string, source: .device),
        "days_since_link_open": .init(type: .int, source: .device),
    ]

    func fact(_ name: String) -> FactSpec? { facts[name] ?? Self.sdkFacts[name] }
}
