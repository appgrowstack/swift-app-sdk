import Foundation

public enum DebugJSON: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([DebugJSON])
    case object([String: DebugJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let flag = try? container.decode(Bool.self) { self = .bool(flag); return }
        if let count = try? container.decode(Int.self) { self = .int(count); return }
        if let number = try? container.decode(Double.self) { self = .double(number); return }
        if let text = try? container.decode(String.self) { self = .string(text); return }
        if let list = try? container.decode([DebugJSON].self) { self = .array(list); return }
        self = .object(try container.decode([String: DebugJSON].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let flag): try container.encode(flag)
        case .int(let count): try container.encode(count)
        case .double(let number): try container.encode(number)
        case .string(let text): try container.encode(text)
        case .array(let list): try container.encode(list)
        case .object(let object): try container.encode(object)
        }
    }

    public static func string(_ value: String?) -> DebugJSON {
        value.map(DebugJSON.string) ?? .null
    }

    public func data() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    public var text: String {
        String(decoding: data(), as: UTF8.self)
    }

    public var maskingFreeText: DebugJSON {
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
