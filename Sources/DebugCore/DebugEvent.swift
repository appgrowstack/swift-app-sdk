import Foundation
import RulesCore

public enum DebugEvent: Sendable, Hashable {
    case menuOpened(DebugOpening)
    case overrideChanged(DebugOverrideKind, value: String)
    case reset(id: String)
    case scenarioApplied(id: String)

    public var name: String {
        switch self {
        case .menuOpened: "debug_menu_opened"
        case .overrideChanged: "debug_override_changed"
        case .reset: "debug_reset"
        case .scenarioApplied: "debug_scenario_applied"
        }
    }

    public var parameters: [String: String] {
        switch self {
        case .menuOpened(let via): ["via": via.rawValue]
        case .overrideChanged(let kind, let value): ["kind": kind.rawValue, "value": Self.token(value)]
        case .reset(let id): ["id": id]
        case .scenarioApplied(let id): ["id": id.replacingOccurrences(of: "-", with: "_")]
        }
    }

    static func token(_ value: String) -> String {
        let kept = String(value.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_.:+-".unicodeScalars.contains($0)) }
            .map(Character.init).prefix(200))
        return kept.isEmpty ? "off" : kept
    }
}

public struct DebugLoggedEvent: Sendable, Hashable {
    public let name: String
    public let at: Date
    public let props: [String: JSONValue]
    public let debug: Bool

    public init(name: String, at: Date, props: [String: JSONValue], debug: Bool) {
        self.name = name
        self.at = at
        self.props = props
        self.debug = debug
    }
}

public final class DebugLog<Entry: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [Entry] = []
    public let capacity: Int

    public init(capacity: Int) {
        self.capacity = capacity
    }

    public func append(_ entry: Entry) {
        lock.withLock {
            entries.append(entry)
            if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        }
    }

    public var recent: [Entry] {
        lock.withLock { entries.reversed() }
    }

    public func clear() {
        lock.withLock { entries.removeAll() }
    }
}

public final class DebugRecords: Sendable {
    public static let eventCapacity = 50
    public static let traceCapacity = 20

    public let events = DebugLog<DebugLoggedEvent>(capacity: DebugRecords.eventCapacity)
    public let traces = DebugLog<JSONValue>(capacity: DebugRecords.traceCapacity)

    public init() {}

    public func record(trace: JSONValue) {
        traces.append(trace.maskingFreeText)
    }
}
