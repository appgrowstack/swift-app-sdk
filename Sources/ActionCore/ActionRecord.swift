public struct ActionRecord: Hashable, Sendable {
    public static let eventName = "action_result"

    public let id: ActionID
    public let outcome: ActionOutcome
    public let reason: ActionReason?
    public let ms: Int

    public init(id: ActionID, result: ActionResult, ms: Int) {
        self.id = id
        self.outcome = result.outcome
        self.reason = result.reason
        self.ms = max(0, ms)
    }

    public var result: ActionResult {
        switch outcome {
        case .done: .done
        case .blocked: .blocked(reason ?? .unknown)
        case .failed: .failed(reason ?? .unknown)
        }
    }

    public var parameters: [String: ActionParameter] {
        var values: [String: ActionParameter] = ["action": .text(id.rawValue), "result": .text(outcome.rawValue), "ms": .count(ms)]
        if let reason { values["reason"] = .text(reason.rawValue) }
        return values
    }
}

public enum ActionParameter: Hashable, Sendable {
    case text(String)
    case count(Int)
}

public struct ActionReporter: Sendable {
    private let send: @Sendable (ActionRecord) -> Void

    public init(_ send: @escaping @Sendable (ActionRecord) -> Void) {
        self.send = send
    }

    public func report(_ record: ActionRecord) {
        send(record)
    }

    public static func + (lhs: ActionReporter, rhs: ActionReporter) -> ActionReporter {
        ActionReporter { record in
            lhs.report(record)
            rhs.report(record)
        }
    }
}
