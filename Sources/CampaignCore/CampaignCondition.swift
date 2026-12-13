import Foundation

indirect enum CampaignCondition: Sendable, Equatable {
    case all([CampaignCondition])
    case any([CampaignCondition])
    case leaf(Subject, Operator)
    case segment(String, not: Bool)
    case count(CampaignCountCondition)

    enum Subject: Sendable, Equatable {
        case prop(String)
        case fact(String)
    }

    enum Operator: Sendable, Equatable {
        case eq(CampaignValue)
        case ne(CampaignValue)
        case `in`([CampaignValue])
        case notIn([CampaignValue])
        case gte(Double)
        case lte(Double)
        case exists(Bool)
    }

    static let maxDepth = 3
    static let maxCountDays = 90
    static let operatorNames: Set<String> = ["eq", "ne", "in", "not_in", "gte", "lte", "exists"]

    enum SubjectKind { case prop, fact }

    static func parse(_ json: JSONValue, subject kind: SubjectKind, registry: CampaignRegistry,
                      depth: Int = 0, anyFact: Bool = false) throws(CampaignRejection) -> CampaignCondition {
        guard let object = json.object, !object.isEmpty else { throw .invalid }
        if object.count == 1, let (key, value) = object.first, key == "all" || key == "any" {
            guard depth < maxDepth, let items = value.array, !items.isEmpty else { throw .invalid }
            var children: [CampaignCondition] = []
            for item in items {
                children.append(try parse(item, subject: kind, registry: registry, depth: depth + 1, anyFact: anyFact))
            }
            return key == "all" ? .all(children) : .any(children)
        }
        if kind == .fact, let segment = object["segment"] {
            guard let id = segment.string, !id.isEmpty else { throw .invalid }
            if object.count == 1 { return .segment(id, not: false) }
            guard object.count == 2, let not = object["not"]?.bool else { throw .invalid }
            return .segment(id, not: not)
        }
        if kind == .fact, let measure = CampaignCountCondition.Measure.allCases.first(where: { object[$0.rawValue] != nil }) {
            return try parseCount(object, measure: measure, registry: registry)
        }
        let subjectKey = kind == .prop ? "prop" : "fact"
        guard object.count == 2, let name = object[subjectKey]?.string,
              let (opName, opValue) = object.first(where: { $0.key != subjectKey }) else { throw .invalid }
        guard operatorNames.contains(opName) else { throw .init(.unknownOperator) }
        let subject: Subject
        if kind == .fact {
            guard anyFact || registry.fact(name) != nil else { throw .init(.unknownFact) }
            subject = .fact(name)
        } else {
            subject = .prop(name)
        }
        return .leaf(subject, try parseOperator(opName, opValue))
    }

    private static func parseCount(_ object: [String: JSONValue], measure: CampaignCountCondition.Measure,
                                   registry: CampaignRegistry) throws(CampaignRejection) -> CampaignCondition {
        guard object.count == 2, let spec = object[measure.rawValue]?.object,
              let (opName, opValue) = object.first(where: { $0.key != measure.rawValue }) else { throw .invalid }
        guard measure.operators.contains(opName) else { throw operatorNames.contains(opName) ? .invalid : .init(.unknownOperator) }
        guard spec.keys.allSatisfy(measure.specKeys.contains), let event = spec["event"]?.string, !event.isEmpty else { throw .invalid }
        var withinDays: Int?
        if let raw = spec["within_days"] {
            guard let days = raw.int, (1...maxCountDays).contains(days) else { throw .invalid }
            withinDays = days
        }
        let whereJSON = spec["where"] ?? .null
        let condition = whereJSON.isNull ? nil : try parse(whereJSON, subject: .prop, registry: registry)
        if opName != "exists" {
            guard let value = opValue.int, value >= 0 else { throw .invalid }
        }
        return .count(CampaignCountCondition(measure: measure, key: CampaignCountKey(event: event, whereJSON: whereJSON),
                                             condition: condition, withinDays: withinDays, op: try parseOperator(opName, opValue)))
    }

    private static func parseOperator(_ name: String, _ value: JSONValue) throws(CampaignRejection) -> Operator {
        switch name {
        case "eq", "ne":
            guard let scalar = value.scalar else { throw .invalid }
            return name == "eq" ? .eq(scalar) : .ne(scalar)
        case "in", "not_in":
            guard let items = value.array, (1...50).contains(items.count) else { throw .invalid }
            let scalars = items.compactMap(\.scalar)
            guard scalars.count == items.count, Set(scalars.map(\.kind)).count == 1 else { throw .invalid }
            return name == "in" ? .in(scalars) : .notIn(scalars)
        case "gte", "lte":
            guard let number = value.number else { throw .invalid }
            return name == "gte" ? .gte(number) : .lte(number)
        default:
            guard let flag = value.bool else { throw .invalid }
            return .exists(flag)
        }
    }

    var facts: [String] {
        switch self {
        case .all(let children), .any(let children): children.flatMap(\.facts)
        case .leaf(.fact(let name), _): [name]
        case .leaf, .segment, .count: []
        }
    }

    var countConditions: [CampaignCountCondition] {
        switch self {
        case .all(let children), .any(let children): children.flatMap(\.countConditions)
        case .count(let condition): [condition]
        case .leaf, .segment: []
        }
    }
}

struct CampaignCountKey: Sendable, Hashable {
    let event: String
    let whereJSON: JSONValue
}

struct CampaignCountCondition: Sendable, Equatable {
    enum Measure: String, Sendable, CaseIterable {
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

    let measure: Measure
    let key: CampaignCountKey
    let condition: CampaignCondition?
    let withinDays: Int?
    let op: CampaignCondition.Operator
}

struct CampaignRejection: Error, Equatable {
    let reason: CampaignRejectReason
    init(_ reason: CampaignRejectReason) { self.reason = reason }
    static let invalid = CampaignRejection(.invalid)
}

enum CampaignLookup: Sendable, Equatable {
    case value(CampaignValue)
    case unavailable
}

extension CampaignCondition.Operator {
    func matches(_ lookup: CampaignLookup) -> Bool? {
        guard case .value(let value) = lookup else {
            if case .exists(let flag) = self { return !flag }
            return false
        }
        switch self {
        case .eq(let operand): return value.equals(operand)
        case .ne(let operand): return value.equals(operand).map { !$0 }
        case .in(let operands):
            guard operands.first?.kind == value.kind else { return nil }
            return operands.contains { value.equals($0) == true }
        case .notIn(let operands):
            guard operands.first?.kind == value.kind else { return nil }
            return !operands.contains { value.equals($0) == true }
        case .gte(let operand): return value.number.map { $0 >= operand }
        case .lte(let operand): return value.number.map { $0 <= operand }
        case .exists(let flag): return flag
        }
    }
}
