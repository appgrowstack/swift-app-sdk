import Foundation
import RulesCore

public struct ScreenSurfaceStreamReader: Sendable {
    public static let maxLineBytes = 256 * 1024
    public static let maxBytes = 1024 * 1024

    public private(set) var call: String?
    public private(set) var state = ScreenSurfaceState.live
    public private(set) var failure: String?
    private var received = 0
    private var line: [UInt8] = []
    private var data: [[UInt8]] = []
    private var afterCarriageReturn = false
    private var described = false

    private static let field = Array("data:".utf8)
    private static let lineFeed = UInt8(ascii: "\n")
    private static let carriageReturn = UInt8(ascii: "\r")
    private static let space = UInt8(ascii: " ")

    public init() {}

    public mutating func push(_ bytes: some Sequence<UInt8>) -> ScreenSurface {
        var operations: [JSONValue] = []
        for byte in bytes {
            guard state == .live else { break }
            received += 1
            guard received <= Self.maxBytes else {
                state = .failed
                break
            }
            if byte == Self.lineFeed, afterCarriageReturn {
                afterCarriageReturn = false
                continue
            }
            afterCarriageReturn = byte == Self.carriageReturn
            if byte == Self.lineFeed || byte == Self.carriageReturn {
                operations += endLine()
            } else {
                line.append(byte)
                if line.count > Self.maxLineBytes { state = .failed }
            }
        }
        return ScreenSurface(state: state, operations: operations)
    }

    public mutating func end() -> ScreenSurface {
        if state == .live { state = .failed }
        return ScreenSurface(state: state)
    }

    private mutating func endLine() -> [JSONValue] {
        let ended = line
        line = []
        guard String(bytes: ended, encoding: .utf8) != nil else {
            state = .failed
            return []
        }
        guard ended.isEmpty else {
            if ended.starts(with: Self.field) {
                let value = ended.dropFirst(Self.field.count)
                data.append(Array(value.first == Self.space ? value.dropFirst() : value))
            }
            return []
        }
        guard !data.isEmpty else { return [] }
        let event = Data(data.joined(separator: [Self.lineFeed]))
        data = []
        guard let operations = read(event) else {
            state = .failed
            return []
        }
        return operations
    }

    private mutating func read(_ text: Data) -> [JSONValue]? {
        guard let event = JSONValue.parse(text)?.object, let type = event["type"]?.string else { return nil }
        switch type {
        case "RUN_STARTED": return started(event)
        case "RUN_ERROR":
            failure = event["code"]?.string
            return nil
        case "RUN_FINISHED":
            guard described else { return nil }
            state = .done
            return []
        case "ACTIVITY_SNAPSHOT", "ACTIVITY_DELTA":
            guard event["activityType"]?.string == "a2ui-surface" else { return [] }
            guard call != nil else { return nil }
            return type == "ACTIVITY_SNAPSHOT" ? snapshot(event["content"]) : delta(event["patch"])
        default: return []
        }
    }

    private mutating func started(_ event: [String: JSONValue]) -> [JSONValue]? {
        guard call == nil, let id = event["runId"]?.string, Self.isCall(id),
              let version = event["protocolVersion"]?.string, version.wholeMatch(of: /1\.[0-9]+/) != nil else { return nil }
        call = id
        return []
    }

    private mutating func snapshot(_ content: JSONValue?) -> [JSONValue]? {
        guard !described, let operations = content?.object?["a2ui_operations"]?.array, !operations.isEmpty,
              operations.allSatisfy(Self.isOperation) else { return nil }
        described = true
        return operations
    }

    private func delta(_ patch: JSONValue?) -> [JSONValue]? {
        guard described, let patch = patch?.array else { return nil }
        var operations: [JSONValue] = []
        for item in patch {
            guard let object = item.object, object["op"]?.string == "add", object["path"]?.string == "/a2ui_operations/-",
                  let value = object["value"], Self.isOperation(value) else { return nil }
            operations.append(value)
        }
        return operations
    }

    static func isCall(_ text: String) -> Bool {
        text.wholeMatch(of: /aic_[A-Za-z0-9]{20}/) != nil
    }

    private static func isOperation(_ value: JSONValue) -> Bool {
        guard let object = value.object, object["version"]?.string == "1.0" else { return false }
        return (object["createSurface"]?.object != nil) != (object["updateComponents"]?.object != nil)
    }
}
