public enum EventKind: String, Sendable, CaseIterable {

    case screen

    case impression

    case interaction

    case outcome
}

public enum DedupScope: String, Sendable, CaseIterable {

    case session

    case install

    case always
}
