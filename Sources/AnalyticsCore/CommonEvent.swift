public enum CommonEvent: AnalyticsEvent, Equatable {

    case firstOpen(kind: FirstOpenKind)

    case internalDevice

    public var name: String {
        switch self {
        case .firstOpen: return "first_open"
        case .internalDevice: return "internal_device"
        }
    }

    public var parameters: [String: AnalyticsValue] {
        switch self {
        case let .firstOpen(kind): return ["kind": .text(kind.rawValue)]
        case .internalDevice: return [:]
        }
    }

    public var kind: EventKind { .outcome }

    public var dedup: DedupScope { .install }
}

public enum FirstOpenKind: String, Sendable, CaseIterable {
    case fresh
    case upgraded
}
