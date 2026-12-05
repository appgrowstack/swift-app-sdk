public enum ConfigEvent: Sendable, Hashable {
    case exposed(key: String, experiment: String, variant: String, setVersion: Int, propensity: Double,
                 assignmentSource: ConfigAssignment.Source)
    case rejected(key: String, reason: RejectReason, setVersion: Int)

    public enum RejectReason: String, Sendable, Hashable {
        case parseError = "parse_error"
        case schemaTooNew = "schema_too_new"
        case invalid
        case typeMismatch = "type_mismatch"
        case badSignature = "bad_signature"
    }

    public var name: String {
        switch self {
        case .exposed: "config_exposed"
        case .rejected: "config_rejected"
        }
    }

    public var parameters: [String: ConfigJSON] {
        switch self {
        case let .exposed(key, experiment, variant, setVersion, propensity, assignmentSource):
            return [
                "key": .string(key), "experiment": .string(experiment), "variant": .string(variant), "set_version": .int(setVersion),
                "propensity": .double(propensity), "policy_version": .int(setVersion),
                "assignment_source": .string(assignmentSource.rawValue)
            ]
        case let .rejected(key, reason, setVersion):
            return ["key": .string(key), "reason": .string(reason.rawValue), "set_version": .int(setVersion)]
        }
    }
}

public enum ConfigValueSource: String, Sendable, Hashable {
    case fallback
    case rule
    case experiment
    case globalHoldout = "global_holdout"
    case `default`
}

public struct ConfigRead: Sendable, Hashable {
    public let key: String
    public let value: ConfigJSON
    public let source: ConfigValueSource
    public let variant: String?
    public let experiment: String?

    public init(key: String, value: ConfigJSON, source: ConfigValueSource, variant: String? = nil, experiment: String? = nil) {
        self.key = key
        self.value = value
        self.source = source
        self.variant = variant
        self.experiment = experiment
    }
}
