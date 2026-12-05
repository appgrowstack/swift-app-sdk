import Foundation

indirect enum ConfigCondition: Sendable {
    case all([ConfigCondition])
    case any([ConfigCondition])
    case leaf(fact: String, op: Operator)
    case segment(String, not: Bool)

    enum Operator: Sendable {
        case eq(ConfigJSON)
        case ne(ConfigJSON)
        case oneOf([ConfigJSON])
        case noneOf([ConfigJSON])
        case gte(Double)
        case lte(Double)
        case exists(Bool)
    }

    struct Invalid: Error {}

    static let maxDepth = 3
    private static let operators: Set<String> = ["eq", "ne", "in", "not_in", "gte", "lte", "exists"]

    static func parse(_ json: ConfigJSON?, depth: Int = 0) throws -> ConfigCondition {
        guard let object = json?.object, !object.isEmpty else { throw Invalid() }
        if object.count == 1, let entry = object.first, entry.key == "all" || entry.key == "any" {
            guard depth < maxDepth, let list = entry.value.array, !list.isEmpty else { throw Invalid() }
            let children = try list.map { try parse($0, depth: depth + 1) }
            return entry.key == "all" ? .all(children) : .any(children)
        }
        if let segment = object["segment"] {
            guard let id = segment.string, id.wholeMatch(of: /[a-z][a-z0-9_]{0,39}/) != nil else { throw Invalid() }
            switch object.count {
            case 1: return .segment(id, not: false)
            case 2:
                guard object["not"] == .bool(true) else { throw Invalid() }
                return .segment(id, not: true)
            default: throw Invalid()
            }
        }
        guard object.count == 2, let fact = object["fact"]?.string,
              let entry = object.first(where: { $0.key != "fact" }),
              operators.contains(entry.key) else { throw Invalid() }
        return .leaf(fact: fact, op: try parseOperator(entry.key, entry.value))
    }

    private static func isScalar(_ value: ConfigJSON) -> Bool {
        switch value {
        case .bool, .string, .int: true
        case .double(let d): d.isFinite
        default: false
        }
    }

    private static func parseOperator(_ name: String, _ value: ConfigJSON) throws -> Operator {
        switch name {
        case "eq", "ne":
            guard isScalar(value) else { throw Invalid() }
            return name == "eq" ? .eq(value) : .ne(value)
        case "in", "not_in":
            guard let list = value.array, (1...50).contains(list.count), list.allSatisfy(isScalar),
                  Set(list.map(kind)).count == 1 else { throw Invalid() }
            return name == "in" ? .oneOf(list) : .noneOf(list)
        case "gte", "lte":
            guard let number = value.number else { throw Invalid() }
            return name == "gte" ? .gte(number) : .lte(number)
        default:
            guard let flag = value.bool else { throw Invalid() }
            return .exists(flag)
        }
    }

    enum Kind: Hashable { case string, number, bool, other }

    static func kind(_ value: ConfigJSON) -> Kind {
        switch value {
        case .string: .string
        case .int, .double: .number
        case .bool: .bool
        default: .other
        }
    }

    private static func equals(_ a: ConfigJSON, _ b: ConfigJSON) -> Bool? {
        guard kind(a) == kind(b) else { return nil }
        return a.sameValue(as: b)
    }

    static func matches(_ op: Operator, _ value: ConfigJSON?) -> Bool? {
        guard let value else {
            if case .exists(let want) = op { return !want }
            return false
        }
        switch op {
        case .eq(let want): return equals(value, want)
        case .ne(let want): return equals(value, want).map { !$0 }
        case .oneOf(let list), .noneOf(let list):
            guard kind(list[0]) == kind(value) else { return nil }
            let hit = list.contains { equals(value, $0) == true }
            if case .oneOf = op { return hit }
            return !hit
        case .gte(let bound): return value.number.map { $0 >= bound }
        case .lte(let bound): return value.number.map { $0 <= bound }
        case .exists(let want): return want
        }
    }

    func evaluate(_ facts: [String: ConfigJSON], segments: Set<String> = []) -> Bool {
        switch self {
        case .all(let children): children.allSatisfy { $0.evaluate(facts, segments: segments) }
        case .any(let children): children.contains { $0.evaluate(facts, segments: segments) }
        case .leaf(let fact, let op): Self.matches(op, facts[fact]) == true
        case .segment(let id, let not): segments.contains(id) != not
        }
    }
}
