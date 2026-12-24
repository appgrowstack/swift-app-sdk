import Foundation

public enum RuleRejection: Error, Sendable, Equatable {
    case invalid
    case unknownOperator
    case unknownFact
}

public struct RuleGrammar: Sendable {
    public enum Subject: String, Sendable { case prop, fact }

    public let subject: Subject
    public let allowsCounts: Bool
    public let knowsFact: @Sendable (String) -> Bool

    public static let props = RuleGrammar(subject: .prop, allowsCounts: false, knowsFact: { _ in false })

    public static func facts(allowsCounts: Bool, knowsFact: @escaping @Sendable (String) -> Bool = { _ in true }) -> RuleGrammar {
        RuleGrammar(subject: .fact, allowsCounts: allowsCounts, knowsFact: knowsFact)
    }
}

public indirect enum RuleCondition: Sendable, Equatable {
    case all([RuleCondition])
    case any([RuleCondition])
    case leaf(Subject, RuleOperator)
    case segment(String, not: Bool)
    case count(RuleCount)

    public enum Subject: Sendable, Equatable {
        case prop(String)
        case fact(String)
    }

    public static let maxDepth = 3
    public static let maxCountDays = 90

    public static func parse(_ json: JSONValue, _ grammar: RuleGrammar) throws(RuleRejection) -> RuleCondition {
        try parse(json, grammar, depth: 0)
    }

    private static func parse(_ json: JSONValue, _ grammar: RuleGrammar, depth: Int) throws(RuleRejection) -> RuleCondition {
        guard let object = json.object, !object.isEmpty else { throw .invalid }
        if object.count == 1, let (key, value) = object.first, key == "all" || key == "any" {
            guard depth < maxDepth, let items = value.array, !items.isEmpty else { throw .invalid }
            var children: [RuleCondition] = []
            for item in items { children.append(try parse(item, grammar, depth: depth + 1)) }
            return key == "all" ? .all(children) : .any(children)
        }
        if grammar.subject == .fact, object["segment"] != nil { return try parseSegment(object) }
        if grammar.allowsCounts, let measure = RuleCount.Measure.allCases.first(where: { object[$0.rawValue] != nil }) {
            return .count(try RuleCount.parse(object, measure: measure))
        }
        let subjectKey = grammar.subject.rawValue
        guard object.count == 2, let name = object[subjectKey]?.string,
              let (opName, opValue) = object.first(where: { $0.key != subjectKey }) else { throw .invalid }
        guard RuleOperator.names.contains(opName) else { throw .unknownOperator }
        if grammar.subject == .fact, !grammar.knowsFact(name) { throw .unknownFact }
        return .leaf(grammar.subject == .fact ? .fact(name) : .prop(name), try RuleOperator.parse(opName, opValue))
    }

    private static func parseSegment(_ object: [String: JSONValue]) throws(RuleRejection) -> RuleCondition {
        guard let id = object["segment"]?.string, id.wholeMatch(of: /[a-z][a-z0-9_]{0,39}/) != nil else { throw .invalid }
        if object.count == 1 { return .segment(id, not: false) }
        guard object.count == 2, object["not"] == .bool(true) else { throw .invalid }
        return .segment(id, not: true)
    }

    public var facts: [String] {
        switch self {
        case .all(let children), .any(let children): children.flatMap(\.facts)
        case .leaf(.fact(let name), _): [name]
        case .leaf, .segment, .count: []
        }
    }

    public var counts: [RuleCount] {
        switch self {
        case .all(let children), .any(let children): children.flatMap(\.counts)
        case .count(let condition): [condition]
        case .leaf, .segment: []
        }
    }

    public func holds(props: [String: JSONValue] = [:], facts: [String: JSONValue] = [:], segments: Set<String> = []) -> Bool {
        switch self {
        case .all(let children): children.allSatisfy { $0.holds(props: props, facts: facts, segments: segments) }
        case .any(let children): children.contains { $0.holds(props: props, facts: facts, segments: segments) }
        case .leaf(.prop(let name), let op): op.matches(props[name]) == true
        case .leaf(.fact(let name), let op): op.matches(facts[name]) == true
        case .segment(let id, let not): segments.contains(id) != not
        case .count: false
        }
    }
}

public enum RuleOperator: Sendable, Equatable {
    case eq(JSONValue)
    case ne(JSONValue)
    case oneOf([JSONValue])
    case noneOf([JSONValue])
    case gte(Double)
    case lte(Double)
    case exists(Bool)

    static let names: Set<String> = ["eq", "ne", "in", "not_in", "gte", "lte", "exists"]

    static func parse(_ name: String, _ value: JSONValue) throws(RuleRejection) -> RuleOperator {
        switch name {
        case "eq", "ne":
            guard ScalarKind(value) != nil else { throw .invalid }
            return name == "eq" ? .eq(value) : .ne(value)
        case "in", "not_in":
            guard let items = value.array, (1...50).contains(items.count) else { throw .invalid }
            let kinds = items.compactMap(ScalarKind.init)
            guard kinds.count == items.count, Set(kinds).count == 1 else { throw .invalid }
            return name == "in" ? .oneOf(items) : .noneOf(items)
        case "gte", "lte":
            guard let number = value.number else { throw .invalid }
            return name == "gte" ? .gte(number) : .lte(number)
        default:
            guard let flag = value.bool else { throw .invalid }
            return .exists(flag)
        }
    }

    public func matches(_ value: JSONValue?) -> Bool? {
        guard let value else {
            if case .exists(let wanted) = self { return !wanted }
            return false
        }
        switch self {
        case .eq(let operand): return Self.equals(value, operand)
        case .ne(let operand): return Self.equals(value, operand).map { !$0 }
        case .oneOf(let operands): return Self.contains(operands, value)
        case .noneOf(let operands): return Self.contains(operands, value).map { !$0 }
        case .gte(let bound): return value.number.map { $0 >= bound }
        case .lte(let bound): return value.number.map { $0 <= bound }
        case .exists(let wanted): return wanted
        }
    }

    private static func contains(_ operands: [JSONValue], _ value: JSONValue) -> Bool? {
        guard let first = operands.first, ScalarKind(first) == ScalarKind(value) else { return nil }
        return operands.contains { $0.sameValue(as: value) }
    }

    private static func equals(_ value: JSONValue, _ operand: JSONValue) -> Bool? {
        guard ScalarKind(value) == ScalarKind(operand) else { return nil }
        return value.sameValue(as: operand)
    }

    private enum ScalarKind: Hashable {
        case string, number, bool

        init?(_ value: JSONValue) {
            switch value {
            case .string: self = .string
            case .int: self = .number
            case .double(let number) where number.isFinite: self = .number
            case .bool: self = .bool
            default: return nil
            }
        }
    }
}

public struct RuleCountKey: Sendable, Hashable {
    public let event: String
    public let whereJSON: JSONValue

    public init(event: String, whereJSON: JSONValue) {
        self.event = event
        self.whereJSON = whereJSON
    }
}

public struct RuleCount: Sendable, Equatable {
    public enum Measure: String, Sendable, CaseIterable {
        case eventCount = "event_count"
        case daysSinceEvent = "days_since_event"

        var operators: Set<String> {
            switch self {
            case .eventCount: ["eq", "ne", "gte", "lte"]
            case .daysSinceEvent: ["eq", "gte", "lte", "exists"]
            }
        }

        var specKeys: Set<String> {
            switch self {
            case .eventCount: ["event", "where", "within_days"]
            case .daysSinceEvent: ["event", "where"]
            }
        }
    }

    public let measure: Measure
    public let key: RuleCountKey
    public let condition: RuleCondition?
    public let withinDays: Int?
    public let op: RuleOperator

    static func parse(_ object: [String: JSONValue], measure: Measure) throws(RuleRejection) -> RuleCount {
        guard object.count == 2, let spec = object[measure.rawValue]?.object,
              let (opName, opValue) = object.first(where: { $0.key != measure.rawValue }) else { throw .invalid }
        guard measure.operators.contains(opName) else { throw RuleOperator.names.contains(opName) ? .invalid : .unknownOperator }
        guard spec.keys.allSatisfy(measure.specKeys.contains), let event = spec["event"]?.string, !event.isEmpty else { throw .invalid }
        var withinDays: Int?
        if let raw = spec["within_days"] {
            guard let days = raw.int, (1...RuleCondition.maxCountDays).contains(days) else { throw .invalid }
            withinDays = days
        }
        let whereJSON = spec["where"] ?? .null
        let condition = whereJSON.isNull ? nil : try RuleCondition.parse(whereJSON, .props)
        if opName != "exists" {
            guard let value = opValue.int, value >= 0 else { throw .invalid }
        }
        return RuleCount(measure: measure, key: RuleCountKey(event: event, whereJSON: whereJSON), condition: condition,
                         withinDays: withinDays, op: try RuleOperator.parse(opName, opValue))
    }
}
