import Foundation

public final class ConfigSession: @unchecked Sendable {
    public static let schemaVersion = 1

    private struct LoadedSet {
        let project: String
        let version: Int
        let flags: [String: ConfigJSON]
        let globalHoldout: Bool
    }

    private let lock = NSLock()
    private let set: LoadedSet?
    private let facts: [String: ConfigJSON]
    private let person: String
    private let internalDevice: Bool
    private let segments: Set<String>
    private let assignment: ConfigAssignment
    private let now: Date
    private var parsed: [String: Result<ConfigFlag, ConfigFlag.Invalid>] = [:]
    private var sent: Set<String> = []
    private var exposed: Set<String> = []
    private var pending: [ConfigEvent] = []

    public init(set: Data?, stored: Data? = nil, facts: [String: ConfigJSON], person: String, assignment: ConfigAssignment,
                internalDevice: Bool, segments: Set<String> = [], now: Date) {
        self.facts = facts
        self.person = person
        self.internalDevice = internalDevice
        self.segments = segments
        self.assignment = assignment
        self.now = now
        var rejected: ConfigEvent?
        self.set = Self.load(set, stored: stored, rejected: &rejected)
        if let rejected { record(rejected) }
    }

    private static func asSet(_ json: ConfigJSON?) -> LoadedSet? {
        guard let object = json?.object, object["schema_version"]?.int == schemaVersion,
              let project = object["project"]?.string, let version = object["version"]?.int,
              let flags = object["flags"]?.object else { return nil }
        return LoadedSet(project: project, version: version, flags: flags, globalHoldout: object["global_holdout"]?.bool ?? false)
    }

    private static func load(_ data: Data?, stored: Data?, rejected: inout ConfigEvent?) -> LoadedSet? {
        let fallback = { stored.flatMap(ConfigJSON.parse).flatMap(asSet) }
        guard let data else { return fallback() }
        guard let json = ConfigJSON.parse(data), let object = json.object else {
            rejected = .rejected(key: "_set", reason: .parseError, setVersion: 0)
            return fallback()
        }
        guard object["schema_version"]?.int == schemaVersion else {
            rejected = .rejected(key: "_set", reason: .schemaTooNew, setVersion: object["version"]?.int ?? 0)
            return fallback()
        }
        guard let set = asSet(json) else {
            rejected = .rejected(key: "_set", reason: .parseError, setVersion: 0)
            return fallback()
        }
        return set
    }

    public var setVersion: Int { self.set?.version ?? 0 }

    private func record(_ event: ConfigEvent) {
        let id: String
        switch event {
        case let .exposed(key, _, _, _, _, _): id = "e:\(key)"
        case let .rejected(key, reason, version): id = "r:\(key):\(reason.rawValue):\(version)"
        }
        guard sent.insert(id).inserted else { return }
        pending.append(event)
    }

    public func takeRecords() -> [ConfigEvent] {
        lock.withLock {
            defer { pending.removeAll() }
            return pending
        }
    }

    public func read(_ key: String, as type: ConfigFlagType, fallback: ConfigJSON) -> ConfigRead {
        lock.withLock { unlockedRead(key, as: type, fallback: fallback) }
    }

    private func unlockedRead(_ key: String, as type: ConfigFlagType, fallback: ConfigJSON) -> ConfigRead {
        let miss = ConfigRead(key: key, value: fallback, source: .fallback, variant: nil)
        guard let set, let raw = set.flags[key] else { return miss }
        let result = parsed[key] ?? Result { try ConfigFlag(raw) }.mapError { _ in ConfigFlag.Invalid() }
        parsed[key] = result
        guard case .success(let flag) = result else {
            record(.rejected(key: key, reason: .invalid, setVersion: set.version))
            return miss
        }
        guard flag.type == type else {
            record(.rejected(key: key, reason: .typeMismatch, setVersion: set.version))
            return miss
        }
        if let rule = flag.rules.first(where: { $0.matches(facts, segments: segments) }) {
            return ConfigRead(key: key, value: rule.value, source: .rule, variant: nil)
        }
        if let experiment = flag.experiment, experiment.applies(at: now, facts: facts) {
            if set.globalHoldout, ConfigVariant.inGlobalHoldout(project: set.project, person: person, internalDevice: internalDevice) {
                return ConfigRead(key: key, value: experiment.variants[0].value, source: .globalHoldout, variant: nil)
            }
            let weights = experiment.variants.map(\.weight)
            let pinned = internalDevice || (experiment.priceTest && assignment.source == .installID)
            let index = ConfigVariant.index(project: set.project, assignmentID: assignment.id, experiment: experiment.id,
                                            weights: weights, internalDevice: pinned)
            let chosen = experiment.variants[index]
            if exposed.insert(key).inserted {
                let propensity = ConfigVariant.propensity(weights: weights, index: index, internalDevice: pinned)
                record(.exposed(key: key, experiment: experiment.id, variant: chosen.name, setVersion: set.version,
                                propensity: propensity, assignmentSource: assignment.source))
            }
            return ConfigRead(key: key, value: chosen.value, source: .experiment, variant: chosen.name, experiment: experiment.id)
        }
        return ConfigRead(key: key, value: flag.defaultValue, source: .default, variant: nil)
    }
}
