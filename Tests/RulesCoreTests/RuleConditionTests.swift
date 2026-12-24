import Foundation
import RulesCore
import Testing

private let facts = RuleGrammar.facts(allowsCounts: true)

private func parse(_ text: String, _ grammar: RuleGrammar = facts) throws -> RuleCondition {
    try RuleCondition.parse(#require(JSONValue.parse(text)), grammar)
}

struct SegmentCasesTests {
    static let names = (try? FileManager.default.contentsOfDirectory(atPath: casesDirectory.appending(path: "segments").path))?.sorted() ?? []

    @Test func theTableIsThere() { #expect(Self.names.count >= 8) }

    @Test(arguments: names) func segments(_ name: String) throws {
        let json = try #require(JSONValue.parse(Data(contentsOf: casesDirectory.appending(path: "segments/\(name)")))?.object)
        let condition = try RuleCondition.parse(#require(json["condition"]), facts)
        let holds = condition.holds(facts: json["facts"]?.object ?? [:], segments: Set((json["segments"]?.array ?? []).compactMap(\.string)))
        #expect(holds == json["expect"]?.object?["match"]?.bool)
    }
}

struct RuleConditionTests {
    @Test(arguments: [
        #"{"segment":"a","not":false}"#, #"{"segment":"a","not":1}"#, #"{"segment":"a","eq":true}"#, #"{"segment":"Bad-Id"}"#, #"{"segment":""}"#,
        #"{"segment":"a","not":true,"note":1}"#, #"{"all":[]}"#, #"{}"#, #"{"fact":"x"}"#, #"{"fact":"x","in":[]}"#, #"{"fact":"x","in":[1,"a"]}"#,
        #"{"fact":"x","in":[[1]]}"#, #"{"fact":"x","eq":null}"#, #"{"fact":"x","gte":"1"}"#, #"{"fact":"x","exists":1}"#,
        #"{"event_count":{"event":"e"},"exists":true}"#, #"{"event_count":{"event":"e"},"gte":1.5}"#, #"{"event_count":{"event":"e","within_days":91},"gte":1}"#,
        #"{"days_since_event":{"event":"e","within_days":3},"gte":1}"#, #"{"all":[{"all":[{"all":[{"all":[{"fact":"x","eq":1}]}]}]}]}"#,
    ]) func invalid(_ text: String) {
        #expect(throws: RuleRejection.invalid) { try parse(text) }
    }

    @Test func otherRejections() {
        #expect(throws: RuleRejection.unknownOperator) { try parse(#"{"fact":"x","like":"a"}"#) }
        #expect(throws: RuleRejection.unknownOperator) { try parse(#"{"event_count":{"event":"e"},"like":1}"#) }
        #expect(throws: RuleRejection.unknownFact) { try parse(#"{"fact":"x","eq":1}"#, .facts(allowsCounts: true, knowsFact: { $0 == "y" })) }
        #expect(throws: RuleRejection.invalid) { try parse(#"{"event_count":{"event":"e"},"gte":1}"#, .facts(allowsCounts: false)) }
        #expect(throws: RuleRejection.invalid) { try parse(#"{"segment":"a"}"#, .props) }
    }

    @Test func valuesOfAnotherKindAreAMismatchNotAMiss() {
        #expect(RuleOperator.eq(.string("1")).matches(.int(1)) == nil)
        #expect(RuleOperator.eq(.int(1)).matches(.double(1)) == true)
        #expect(RuleOperator.noneOf([.int(1), .int(2)]).matches(.int(3)) == true)
        #expect(RuleOperator.oneOf([.int(1)]).matches(.string("1")) == nil)
        #expect(RuleOperator.ne(.int(1)).matches(nil) == false)
        #expect(RuleOperator.exists(false).matches(nil) == true)
    }

    @Test func aCountKeepsItsEventAndWhere() throws {
        let condition = try parse(#"{"any":[{"event_count":{"event":"e","where":{"prop":"n","gte":1.0},"within_days":7},"gte":2},{"fact":"x","eq":1}]}"#)
        #expect(condition.facts == ["x"])
        #expect(condition.counts.map(\.key) == [RuleCountKey(event: "e", whereJSON: .object(["prop": .string("n"), "gte": .int(1)]))])
        #expect(condition.counts.first?.withinDays == 7)
        #expect(condition.counts.first?.condition?.holds(props: ["n": .int(1)]) == true)
    }
}
