import Foundation
import RulesCore

public enum ConfigFlagType: String, Sendable, Hashable, CaseIterable {
    case bool, int, double, string, json, text, color

    static let stringMax = 2000

    public func fits(_ value: JSONValue) -> Bool {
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
        let when: RuleCondition?
        let appVersion: [String: AppVersionRange]?
        let value: JSONValue

        func matches(_ facts: [String: JSONValue], segments: Set<String> = []) -> Bool {
            ConfigRule.holds(when: when, appVersion: appVersion, facts: facts, segments: segments)
        }
    }

    struct Invalid: Error {}

    let type: ConfigFlagType
    let defaultValue: JSONValue
    let rules: [Rule]

    private static let keys: Set<String> = ["type", "default", "rules"]
    private static let ruleKeys: Set<String> = ["when", "value", "requires", "exclude_app_versions", "app_version"]

    init(_ json: JSONValue) throws {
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
                rules.append(Rule(when: try ConfigRule.when(rule), appVersion: try ConfigRule.appVersion(rule), value: value))
            }
        }
        self.rules = rules
    }
}

enum ConfigRule {
    static func when(_ object: [String: JSONValue]) throws -> RuleCondition? {
        guard let json = object["when"] else { return nil }
        guard let condition = try? RuleCondition.parse(json, .facts(allowsCounts: false)) else { throw ConfigFlag.Invalid() }
        return condition
    }

    static func appVersion(_ object: [String: JSONValue]) throws -> [String: AppVersionRange]? {
        guard let json = object["app_version"] else { return nil }
        guard let ranges = AppVersionRange.platforms(json) else { throw ConfigFlag.Invalid() }
        return ranges
    }

    static func holds(when: RuleCondition?, appVersion: [String: AppVersionRange]?, facts: [String: JSONValue], segments: Set<String>) -> Bool {
        fits(appVersion, facts: facts) && (when?.holds(facts: facts, segments: segments) ?? true)
    }

    private static func fits(_ ranges: [String: AppVersionRange]?, facts: [String: JSONValue]) -> Bool {
        guard let ranges else { return true }
        guard let platform = facts["platform"]?.string, let text = facts["app_version"]?.string,
              let range = ranges[platform], let version = AppVersion(text) else { return false }
        return range.contains(version)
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
