import Foundation

public enum ConfigFlagType: String, Sendable, Hashable, CaseIterable {
    case bool, int, double, string, json

    public func fits(_ value: ConfigJSON) -> Bool {
        switch self {
        case .bool: value.bool != nil
        case .int: value.int != nil
        case .double: value.number != nil
        case .string: value.string.map { $0.count <= 2000 && $0.utf16.count <= 2000 } ?? false
        case .json: value.object != nil || value.array != nil
        }
    }

}

struct ConfigFlag: Sendable {
    struct Rule: Sendable {
        let when: ConfigCondition?
        let appVersion: [String: ConfigVersionRange]?
        let value: ConfigJSON

        func matches(_ facts: [String: ConfigJSON], segments: Set<String> = []) -> Bool {
            ConfigVersionRange.fits(appVersion, facts: facts) && (when?.evaluate(facts, segments: segments) ?? true)
        }
    }

    struct Variant: Sendable {
        let name: String
        let weight: Int
        let value: ConfigJSON
    }

    struct Experiment: Sendable {
        let id: String
        let variants: [Variant]
        let startsAt: Date
        let endsAt: Date?
        let appVersion: [String: ConfigVersionRange]?
        let priceTest: Bool

        func applies(at now: Date, facts: [String: ConfigJSON]) -> Bool {
            now >= startsAt && (endsAt.map { now < $0 } ?? true) && ConfigVersionRange.fits(appVersion, facts: facts)
        }
    }

    struct Invalid: Error {}

    let type: ConfigFlagType
    let defaultValue: ConfigJSON
    let rules: [Rule]
    let experiment: Experiment?

    private static let keys: Set<String> = ["type", "default", "rules", "experiment"]
    private static let ruleKeys: Set<String> = ["when", "value", "requires", "exclude_app_versions", "app_version"]
    private static var name: Regex<Substring> { /^[a-z0-9_]{1,40}$/ }
    private static var experimentID: Regex<Substring> { /^[a-z0-9-]{3,40}$/ }

    init(_ json: ConfigJSON) throws {
        guard let object = json.object, object.keys.allSatisfy(Self.keys.contains),
              let type = object["type"]?.string.flatMap(ConfigFlagType.init(rawValue:)),
              let value = object["default"], type.fits(value) else { throw Invalid() }
        self.type = type
        defaultValue = value
        var rules: [Rule] = []
        if let raw = object["rules"] {
            guard let list = raw.array, list.count <= 30 else { throw Invalid() }
            for item in list {
                guard let rule = item.object, rule.keys.allSatisfy(Self.ruleKeys.contains),
                      rule["when"] != nil || rule["app_version"] != nil,
                      let value = rule["value"], type.fits(value) else { throw Invalid() }
                let when: ConfigCondition?
                do {
                    when = try rule["when"].map { try ConfigCondition.parse($0) }
                } catch {
                    throw Invalid()
                }
                rules.append(Rule(when: when, appVersion: try Self.appVersion(rule), value: value))
            }
        }
        self.rules = rules
        experiment = try object["experiment"].map { try Self.experiment($0, type: type) }
    }

    private static func experiment(_ json: ConfigJSON, type: ConfigFlagType) throws -> Experiment {
        guard let object = json.object, let id = object["id"]?.string, id.wholeMatch(of: experimentID) != nil,
              let list = object["variants"]?.array, (2...4).contains(list.count) else { throw Invalid() }
        let variants = try list.map { item -> Variant in
            guard let v = item.object, let name = v["name"]?.string, name.wholeMatch(of: Self.name) != nil,
                  let weight = v["weight"]?.int, (1...1000).contains(weight),
                  let value = v["value"], type.fits(value) else { throw Invalid() }
            return Variant(name: name, weight: weight, value: value)
        }
        guard Set(variants.map(\.name)).count == variants.count,
              let metric = object["metric"]?.object, metric["event"]?.string != nil, metric["within_hours"]?.number != nil,
              let startsAt = object["starts_at"]?.string.flatMap(ConfigTime.parse) else { throw Invalid() }
        var endsAt: Date?
        switch object["ends_at"] {
        case .null: endsAt = nil
        case .string(let text):
            guard let date = ConfigTime.parse(text) else { throw Invalid() }
            endsAt = date
        default: throw Invalid()
        }
        let priceTest: Bool
        switch object["price_test"] {
        case nil: priceTest = false
        case .bool(let flag): priceTest = flag
        default: throw Invalid()
        }
        return Experiment(id: id, variants: variants, startsAt: startsAt, endsAt: endsAt, appVersion: try appVersion(object), priceTest: priceTest)
    }

    private static func appVersion(_ object: [String: ConfigJSON]) throws -> [String: ConfigVersionRange]? {
        guard let json = object["app_version"] else { return nil }
        guard let ranges = ConfigVersionRange.platforms(json) else { throw Invalid() }
        return ranges
    }
}

enum ConfigTime {
    static func parse(_ text: String) -> Date? {
        guard text.wholeMatch(of: /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/) != nil else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
