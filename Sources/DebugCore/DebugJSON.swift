import Foundation
import RulesCore

extension JSONValue {
    static func string(_ value: String?) -> JSONValue {
        value.map(JSONValue.string) ?? .null
    }

    public var prettyText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    public var maskingFreeText: JSONValue {
        switch self {
        case .array(let list): .array(list.map(\.maskingFreeText))
        case .object(let object):
            .object(object.reduce(into: [:]) { out, pair in
                if pair.key == "got", case .string(let text) = pair.value {
                    out[pair.key] = .string("<文字列 \(text.count)文字>")
                } else {
                    out[pair.key] = pair.value.maskingFreeText
                }
            })
        default: self
        }
    }
}
