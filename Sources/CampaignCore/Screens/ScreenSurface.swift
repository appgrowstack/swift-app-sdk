import CryptoKit
import Foundation
import RulesCore

public enum ScreenSurfaceState: String, Sendable, Hashable, CaseIterable {
    case live
    case done
    case failed
}

public struct ScreenSurface: Sendable, Hashable {
    public var state: ScreenSurfaceState
    public var operations: [JSONValue]

    public init(state: ScreenSurfaceState, operations: [JSONValue] = []) {
        self.state = state
        self.operations = operations
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let state = object["state"]?.string.flatMap(ScreenSurfaceState.init(rawValue:)),
              let operations = object["operations"]?.array else { return nil }
        self.init(state: state, operations: operations)
    }

    public var json: JSONValue {
        .object(["state": .string(state.rawValue), "operations": .array(operations)])
    }

    public func adding(_ arrived: ScreenSurface) -> ScreenSurface {
        ScreenSurface(state: arrived.state, operations: operations + arrived.operations)
    }
}

public struct ScreenSurfaceSpec: Sendable, Hashable {
    public let task: String
    public let send: [String]
    public let privateNames: [String]

    public init(task: String, send: [String], privateNames: [String] = []) {
        self.task = task
        self.send = send
        self.privateNames = privateNames
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let task = object["task"]?.string, !task.isEmpty, let send = object["send"]?.array else { return nil }
        self.init(task: task, send: send.compactMap(\.string), privateNames: object["private"]?.array?.compactMap(\.string) ?? [])
    }
}

public struct ScreenSurfaceAsk: Sendable, Hashable {
    public let sha256: String
    public let task: String
    public let lang: String
    public let facts: [String: JSONValue]
    public let privateNames: [String]

    public init(sha256: String, task: String, lang: String, facts: [String: JSONValue], privateNames: [String] = []) {
        self.sha256 = sha256
        self.task = task
        self.lang = lang
        self.facts = facts
        self.privateNames = privateNames.sorted()
    }

    public init?(_ request: RemoteScreenRequest, lang: String) {
        guard let surface = request.screen.surface else { return nil }
        let listed = Set(request.screen.facts)
        let hidden = Set(surface.privateNames)
        var facts: [String: JSONValue] = [:]
        for name in surface.send where listed.contains(name) && !hidden.contains(name) { facts[name] = request.facts[name]?.json }
        self.init(sha256: request.screen.sha256, task: surface.task, lang: lang, facts: facts,
                  privateNames: hidden.filter { listed.contains($0) && Self.hasText(request.facts[$0]) })
    }

    private static func hasText(_ fact: RemoteScreenFact?) -> Bool {
        fact?.json.string.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    public var body: JSONValue {
        .object(["task": .string(task), "input": .object([
            "lang": .string(lang), "facts": .object(facts), "private": .array(privateNames.map(JSONValue.string)),
        ])])
    }

    public var key: String {
        Self.digest(JSONValue.object(["sha256": .string(sha256), "ask": body]).text)
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
