import ExperimentCore
import Foundation

struct ConfigExperiment: Sendable {
    struct Variant: Sendable {
        let name: String
        let weight: Int
        let values: [String: ConfigJSON]
    }

    let id: String
    let layer: String
    let buckets: ExperimentBuckets
    let when: ConfigCondition?
    let appVersion: [String: ConfigVersionRange]?
    let variants: [Variant]
    let startsAt: Date
    let endsAt: Date?
    let priceTest: Bool
    let rotation: ExperimentRotation?

    var weights: [Int] { variants.map(\.weight) }

    func changes(_ key: String) -> Bool {
        variants.contains { $0.values[key] != nil }
    }

    func applies(at now: Date, facts: [String: ConfigJSON], segments: Set<String>) -> Bool {
        now >= startsAt && (endsAt.map { now < $0 } ?? true) && ConfigVersionRange.fits(appVersion, facts: facts)
            && (when?.evaluate(facts, segments: segments) ?? true)
    }

    private static let keys: Set<String> = ["id", "layer", "buckets", "when", "app_version", "variants", "starts_at", "ends_at", "price_test", "rotation"]
    private static let variantKeys: Set<String> = ["name", "weight", "values"]
    private static var name: Regex<Substring> { /^[a-z0-9_]{1,40}$/ }
    private static var experimentID: Regex<Substring> { /^[a-z0-9-]{3,40}$/ }

    init(_ json: ConfigJSON) throws {
        guard let object = json.object, object.keys.allSatisfy(Self.keys.contains),
              let id = object["id"]?.string, id.wholeMatch(of: Self.experimentID) != nil,
              let layer = object["layer"]?.string, ExperimentLayer.isName(layer),
              let list = object["variants"]?.array, (2...4).contains(list.count) else { throw ConfigFlag.Invalid() }
        var buckets = ExperimentBuckets.full
        if let raw = object["buckets"] {
            guard let pair = raw.array, pair.count == 2, case .int(let from) = pair[0], case .int(let to) = pair[1],
                  let parsed = ExperimentBuckets(from: from, to: to) else { throw ConfigFlag.Invalid() }
            buckets = parsed
        }
        let variants = try list.map { item -> Variant in
            guard let v = item.object, v.keys.allSatisfy(Self.variantKeys.contains),
                  let name = v["name"]?.string, name.wholeMatch(of: Self.name) != nil,
                  case .int(let weight) = v["weight"], (1...1000).contains(weight),
                  let values = v["values"]?.object, !values.isEmpty, values.keys.allSatisfy(ConfigKey.isValid) else {
                throw ConfigFlag.Invalid()
            }
            return Variant(name: name, weight: weight, values: values)
        }
        guard Set(variants.map(\.name)).count == variants.count,
              let startsAt = object["starts_at"]?.string.flatMap(ConfigTime.parse) else { throw ConfigFlag.Invalid() }
        var endsAt: Date?
        switch object["ends_at"] {
        case .null: endsAt = nil
        case .string(let text):
            guard let date = ConfigTime.parse(text) else { throw ConfigFlag.Invalid() }
            endsAt = date
        default: throw ConfigFlag.Invalid()
        }
        let priceTest: Bool
        switch object["price_test"] {
        case nil: priceTest = false
        case .bool(let flag): priceTest = flag
        default: throw ConfigFlag.Invalid()
        }
        var rotation: ExperimentRotation?
        if let raw = object["rotation"] {
            guard let period = raw.string.flatMap(ExperimentRotation.Period.init(rawValue:)) else { throw ConfigFlag.Invalid() }
            rotation = ExperimentRotation(period: period, startsAt: startsAt)
        }
        let when: ConfigCondition?
        do {
            when = try object["when"].map { try ConfigCondition.parse($0) }
        } catch {
            throw ConfigFlag.Invalid()
        }
        self.id = id
        self.layer = layer
        self.buckets = buckets
        self.when = when
        self.appVersion = try ConfigFlag.appVersion(object)
        self.variants = variants
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.priceTest = priceTest
        self.rotation = rotation
    }
}

public enum ConfigKey {
    public static func isValid(_ key: String) -> Bool {
        key.wholeMatch(of: /[a-z0-9_]{1,40}(\.[a-z0-9_]{1,40}){0,3}/) != nil
    }
}
