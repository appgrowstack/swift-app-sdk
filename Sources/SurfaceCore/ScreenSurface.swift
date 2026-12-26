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
}
