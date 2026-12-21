public enum ActionReadiness: Hashable, Sendable {
    case ready
    case blocked(ActionReason)

    public var reason: ActionReason? {
        switch self {
        case .ready: nil
        case .blocked(let reason): reason
        }
    }

    public var isReady: Bool { self == .ready }
}

public enum ActionOutcome: String, Hashable, Sendable, CaseIterable {
    case done
    case blocked
    case failed
}

public enum ActionResult: Hashable, Sendable {
    case done
    case blocked(ActionReason)
    case failed(ActionReason)

    public var outcome: ActionOutcome {
        switch self {
        case .done: .done
        case .blocked: .blocked
        case .failed: .failed
        }
    }

    public var reason: ActionReason? {
        switch self {
        case .done: nil
        case .blocked(let reason), .failed(let reason): reason
        }
    }
}

public struct ActionFailure: Error, Hashable, Sendable {
    public let reason: ActionReason

    public init(_ reason: ActionReason) {
        self.reason = reason
    }
}
