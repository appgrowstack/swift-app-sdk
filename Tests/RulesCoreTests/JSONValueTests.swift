import Foundation
import RulesCore
import Testing

struct JSONValueTests {
    @Test func readsEveryKindOfValue() {
        #expect(JSONValue.parse(#" {"a":[1,-2.5,true,false,null],"b":"x\n\u3042\ud83d\ude00\/"} "#)
            == .object(["a": .array([.int(1), .double(-2.5), .bool(true), .bool(false), .null]), "b": .string("x\nあ😀/")]))
    }

    @Test func aWholeNumberIsAnIntHoweverItIsWritten() {
        #expect(JSONValue.parse("[3,3.0,3e0,-0.0]") == .array([.int(3), .int(3), .int(3), .int(0)]))
        #expect(JSONValue.parse("1e21") == .double(1e21))
    }

    @Test(arguments: ["", "{", "[1,]", "{\"a\"}", "01", "+1", ".5", "1.", "1e", "-", "tru", "\"a", "\"\\x\"", "\"\\ud800\"", "1 2", "NaN", "1e999"])
    func refusesBrokenText(_ text: String) {
        #expect(JSONValue.parse(text) == nil)
    }

    @Test func refusesTextThatIsTooDeep() {
        #expect(JSONValue.parse(String(repeating: "[", count: 63) + String(repeating: "]", count: 63)) != nil)
        #expect(JSONValue.parse(String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)) == nil)
    }

    @Test func textReadsBackAsTheSameValue() throws {
        let value = JSONValue.object(["z": .int(1), "a": .array([.double(0.1), .null]), "q\"": .string("\u{01}\\\t")])
        #expect(value.text == "{\"a\":[0.1,null],\"q\\\"\":\"\\u0001\\\\\\t\",\"z\":1}")
        #expect(JSONValue.parse(value.data()) == value)
        #expect(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)) == value)
    }

    @Test func numbersOfTheSameSizeAreTheSameValue() {
        #expect(JSONValue.object(["a": .int(1)]).sameValue(as: .object(["a": .double(1)])))
        #expect(!JSONValue.int(1).sameValue(as: .string("1")))
        #expect(!JSONValue.int(9_007_199_254_740_993).sameValue(as: .int(9_007_199_254_740_992)))
    }
}
