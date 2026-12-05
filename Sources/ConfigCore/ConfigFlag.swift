import Foundation

public enum ConfigFlagType: String, Sendable, Hashable, CaseIterable {
    case bool, int, double, string, json, text, color

    static let stringMax = 2000

    public func fits(_ value: ConfigJSON) -> Bool {
        switch self {
        case .bool: value.bool != nil
        case .int: value.int != nil
        case .double: value.number != nil
        case .string: value.string.map { $0.utf16.count <= Self.stringMax } ?? false
        case .json: value.object != nil || value.array != nil
        case .text: ConfigText.isText(value)
        case .color: ConfigColor(value) != nil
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

    struct Invalid: Error {}

    let type: ConfigFlagType
    let defaultValue: ConfigJSON
    let rules: [Rule]

    private static let keys: Set<String> = ["type", "default", "rules"]
    private static let ruleKeys: Set<String> = ["when", "value", "requires", "exclude_app_versions", "app_version"]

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
    }

    static func appVersion(_ object: [String: ConfigJSON]) throws -> [String: ConfigVersionRange]? {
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
