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
    public var turns: [Int: ScreenSurface]

    public init(state: ScreenSurfaceState, operations: [JSONValue] = [], turns: [Int: ScreenSurface] = [:]) {
        self.state = state
        self.operations = operations
        self.turns = turns
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let state = object["state"]?.string.flatMap(ScreenSurfaceState.init(rawValue:)),
              let operations = object["operations"]?.array else { return nil }
        let turns = (object["turns"]?.object ?? [:]).compactMap { name, turn in
            Int(name).flatMap { n in ScreenSurface(json: turn).map { (n, $0) } }
        }
        self.init(state: state, operations: operations, turns: Dictionary(turns, uniquingKeysWith: { _, last in last }))
    }

    public var json: JSONValue {
        var out: [String: JSONValue] = ["state": .string(state.rawValue), "operations": .array(operations)]
        if !turns.isEmpty { out["turns"] = .object(Dictionary(uniqueKeysWithValues: turns.map { (String($0), $1.json) })) }
        return .object(out)
    }

    public func adding(_ arrived: ScreenSurface) -> ScreenSurface {
        ScreenSurface(state: arrived.state, operations: operations + arrived.operations, turns: turns)
    }

    func adding(_ arrived: ScreenSurface, turn: Int?) -> ScreenSurface? {
        guard let turn else { return adding(arrived) }
        guard let asked = turns[turn] else { return nil }
        var next = self
        next.turns[turn] = asked.adding(arrived)
        return next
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

public struct ScreenSurfaceTurn: Sendable, Hashable {
    public let step: String
    public let answers: [String: JSONValue]
    public let thread: String
    public let after: String

    public init(step: String, answers: [String: JSONValue], thread: String, after: String) {
        self.step = step
        self.answers = answers
        self.thread = thread
        self.after = after
    }

    var json: JSONValue {
        .object(["step": .string(step), "answers": .object(answers), "thread": .string(thread), "after": .string(after)])
    }
}

public struct ScreenSurfaceAsk: Sendable, Hashable {
    public let sha256: String
    public let task: String
    public let lang: String
    public let facts: [String: JSONValue]
    public let privateNames: [String]
    public let turn: ScreenSurfaceTurn?

    public init(sha256: String, task: String, lang: String, facts: [String: JSONValue], privateNames: [String] = [],
                turn: ScreenSurfaceTurn? = nil) {
        self.turn = turn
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

    public func with(turn: ScreenSurfaceTurn) -> ScreenSurfaceAsk {
        ScreenSurfaceAsk(sha256: sha256, task: task, lang: lang, facts: facts, privateNames: privateNames, turn: turn)
    }

    public var body: JSONValue {
        var input: [String: JSONValue] = [
            "lang": .string(lang), "facts": .object(facts), "private": .array(privateNames.map(JSONValue.string)),
        ]
        input["turn"] = turn?.json
        return .object(["task": .string(task), "input": .object(input)])
    }

    public var key: String {
        Self.digest(JSONValue.object(["sha256": .string(sha256), "ask": body]).text)
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
