import ExperimentCore
import Foundation
import RulesCore

public final class ConfigSession: @unchecked Sendable {
    public static let schemaVersion = 1

    private struct LoadedSet {
        let project: String
        let version: Int
        let flags: [String: JSONValue]
        let experiments: [JSONValue]
        let globalHoldout: Bool
    }

    private let lock = NSLock()
    private let set: LoadedSet?
    private let facts: [String: JSONValue]
    private let person: String
    private let internalDevice: Bool
    private let segments: Set<String>
    public let assignment: ConfigAssignment
    private let now: Date
    private var parsed: [String: Result<ConfigFlag, ConfigFlag.Invalid>] = [:]
    private var experiments: [ConfigExperiment]?
    private var resolved: [String: ConfigRead] = [:]
    private var sent: Set<String> = []
    private var pending: [ConfigEvent] = []
    private var forced = ConfigPreview.none

    public init(set: Data?, stored: Data? = nil, facts: [String: JSONValue], person: String, assignment: ConfigAssignment,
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

    private static func asSet(_ json: JSONValue?) -> LoadedSet? {
        guard let object = json?.object, object["schema_version"]?.int == schemaVersion,
              let project = object["project"]?.string, let version = object["version"]?.int,
              let flags = object["flags"]?.object else { return nil }
        let experiments: [JSONValue]
        switch object["experiments"] {
        case nil: experiments = []
        case .array(let list): experiments = list
        default: return nil
        }
        return LoadedSet(project: project, version: version, flags: flags, experiments: experiments,
                         globalHoldout: object["global_holdout"]?.bool ?? false)
    }

    private static func load(_ data: Data?, stored: Data?, rejected: inout ConfigEvent?) -> LoadedSet? {
        let fallback = { stored.flatMap(JSONValue.parse).flatMap(asSet) }
        guard let data else { return fallback() }
        guard let json = JSONValue.parse(data), let object = json.object else {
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

    public var experimentVariants: [String: [String]] {
        var out: [String: [String]] = [:]
        for experiment in self.set?.experiments ?? [] {
            guard let object = experiment.object, let id = object["id"]?.string, let variants = object["variants"]?.array else { continue }
            out[id] = variants.compactMap { $0.object?["name"]?.string }
        }
        return out
    }

    public var preview: ConfigPreview {
        get { lock.withLock { forced } }
        set { lock.withLock { forced = newValue } }
    }

    private func record(_ event: ConfigEvent) {
        let id: String
        switch event {
        case let .exposed(exposure): id = "x:\(exposure.arm.experiment)"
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

    public func read(_ key: String, as type: ConfigFlagType, fallback: JSONValue) -> ConfigRead {
        lock.withLock {
            let got = resolve(key, as: type, fallback: fallback)
            resolved[key] = got
            return got
        }
    }

    public func expose(_ key: String, surface: ConfigExposureSurface = .param) {
        lock.withLock {
            guard let arm = resolved[key]?.arm else { return }
            record(.exposed(ConfigExposure(arm: arm, key: key, setVersion: setVersion, assignmentSource: assignment.source,
                                           surface: surface)))
        }
    }

    public func expose(_ arm: ConfigExperimentArm, key: String, surface: ConfigExposureSurface) {
        lock.withLock {
            record(.exposed(ConfigExposure(arm: arm, key: key, setVersion: setVersion, assignmentSource: assignment.source,
                                           surface: surface)))
        }
    }

    private func parsedExperiments() -> [ConfigExperiment] {
        if let experiments { return experiments }
        var out: [ConfigExperiment] = []
        for raw in self.set?.experiments ?? [] {
            do {
                out.append(try ConfigExperiment(raw))
            } catch {
                let id = raw.object?["id"]?.string ?? "?"
                record(.rejected(key: "_experiment:\(id)", reason: .invalid, setVersion: setVersion))
            }
        }
        experiments = out
        return out
    }

    private func finish(_ key: String, _ type: ConfigFlagType, _ value: JSONValue, source: ConfigValueSource,
                        arm: ConfigExperimentArm? = nil, fallback: JSONValue) -> ConfigRead {
        guard type == .text else { return ConfigRead(key: key, value: value, source: source, arm: arm) }
        guard let picked = ConfigText.pick(value, lang: facts["lang"]?.string) else {
            return ConfigRead(key: key, value: fallback, source: .fallbackLang)
        }
        return ConfigRead(key: key, value: .string(picked), source: source, arm: arm)
    }

    private func resolve(_ key: String, as type: ConfigFlagType, fallback: JSONValue) -> ConfigRead {
        let miss = ConfigRead(key: key, value: fallback, source: .fallback)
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
        for experiment in parsedExperiments() where experiment.changes(key) {
            guard let name = forced.variants[experiment.id], let index = experiment.variants.firstIndex(where: { $0.name == name }) else { continue }
            let picked = experiment.variants[index].values[key] ?? flag.defaultValue
            guard type.fits(picked) else {
                record(.rejected(key: key, reason: .invalid, setVersion: set.version))
                return miss
            }
            let arm = ConfigExperimentArm(experiment: experiment.id, variant: name, layer: experiment.layer, propensity: 1)
            return finish(key, type, picked, source: .experiment, arm: arm, fallback: fallback)
        }
        if let rule = flag.rules.first(where: { $0.matches(facts, segments: segments) }) {
            return finish(key, type, rule.value, source: .rule, fallback: fallback)
        }
        for experiment in parsedExperiments() where experiment.changes(key) {
            guard experiment.applies(at: now, facts: facts, segments: segments) else { continue }
            func value(at index: Int) -> JSONValue? {
                guard let value = experiment.variants[index].values[key] else { return flag.defaultValue }
                guard type.fits(value) else {
                    record(.rejected(key: key, reason: .invalid, setVersion: set.version))
                    return nil
                }
                return value
            }
            if set.globalHoldout, GlobalHoldout.side(project: set.project, person: person, internalDevice: internalDevice).side == .holdout {
                guard let held = value(at: 0) else { return miss }
                return finish(key, type, held, source: .globalHoldout, fallback: fallback)
            }
            let assigned = ExperimentAssignment.assign(
                project: set.project, assignmentID: assignment.id, source: assignment.source, experiment: experiment.id,
                layer: experiment.layer, buckets: experiment.buckets, weights: experiment.weights, priceTest: experiment.priceTest,
                rotation: experiment.rotation, now: now, internalDevice: internalDevice
            )
            guard let chosen = assigned.arm else { continue }
            guard let picked = value(at: chosen.index) else { return miss }
            let arm = ConfigExperimentArm(experiment: experiment.id, variant: experiment.variants[chosen.index].name,
                                          layer: experiment.layer, propensity: chosen.propensity)
            return finish(key, type, picked, source: .experiment, arm: arm, fallback: fallback)
        }
        return finish(key, type, flag.defaultValue, source: .default, fallback: fallback)
    }
}
