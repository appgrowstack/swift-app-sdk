import ExperimentCore
import RulesCore

public enum ConfigExposureSurface: String, Sendable, Hashable, CaseIterable {
    case param
    case screen
    case price
}

public struct ConfigExperimentArm: Sendable, Hashable {
    public let experiment: String
    public let variant: String
    public let layer: String
    public let propensity: Double

    public init(experiment: String, variant: String, layer: String, propensity: Double) {
        self.experiment = experiment
        self.variant = variant
        self.layer = layer
        self.propensity = propensity
    }
}

public struct ConfigExposure: Sendable, Hashable {
    public let arm: ConfigExperimentArm
    public let key: String
    public let setVersion: Int
    public let assignmentSource: AssignmentSource
    public let surface: ConfigExposureSurface

    public init(arm: ConfigExperimentArm, key: String, setVersion: Int, assignmentSource: AssignmentSource,
                surface: ConfigExposureSurface) {
        self.arm = arm
        self.key = key
        self.setVersion = setVersion
        self.assignmentSource = assignmentSource
        self.surface = surface
    }
}

public enum ConfigEvent: Sendable, Hashable {
    case exposed(ConfigExposure)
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
        case .exposed: "experiment_exposed"
        case .rejected: "config_rejected"
        }
    }

    public var parameters: [String: JSONValue] {
        switch self {
        case let .exposed(exposure):
            return [
                "experiment": .string(exposure.arm.experiment), "variant": .string(exposure.arm.variant),
                "layer": .string(exposure.arm.layer), "key": .string(exposure.key), "set_version": .int(exposure.setVersion),
                "propensity": .double(exposure.arm.propensity), "policy_version": .int(exposure.setVersion),
                "assignment_source": .string(exposure.assignmentSource.rawValue), "surface": .string(exposure.surface.rawValue)
            ]
        case let .rejected(key, reason, setVersion):
            return ["key": .string(key), "reason": .string(reason.rawValue), "set_version": .int(setVersion)]
        }
    }
}

public enum ConfigValueSource: String, Sendable, Hashable {
    case fallback
    case fallbackLang = "fallback_lang"
    case rule
    case experiment
    case globalHoldout = "global_holdout"
    case `default`
}

public struct ConfigRead: Sendable, Hashable {
    public let key: String
    public let value: JSONValue
    public let source: ConfigValueSource
    public let arm: ConfigExperimentArm?

    public init(key: String, value: JSONValue, source: ConfigValueSource, arm: ConfigExperimentArm? = nil) {
        self.key = key
        self.value = value
        self.source = source
        self.arm = arm
    }

    public var variant: String? { arm?.variant }
}
