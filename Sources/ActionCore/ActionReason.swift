public struct ActionReason: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = ActionCode.normalized(rawValue)
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public init(stringLiteral value: String) {
        self.init(rawValue: value)
    }

    public var description: String { rawValue }

    public var isCommon: Bool { Self.common.contains(self) }

    public static let offline: ActionReason = "offline"
    public static let limit: ActionReason = "limit"
    public static let notAllowed: ActionReason = "not_allowed"
    public static let noData: ActionReason = "no_data"
    public static let server: ActionReason = "server"
    public static let timeout: ActionReason = "timeout"
    public static let busy: ActionReason = "busy"
    public static let notSignedIn: ActionReason = "not_signed_in"
    public static let unavailable: ActionReason = "unavailable"
    public static let cancelled: ActionReason = "cancelled"
    public static let unknown: ActionReason = "unknown"

    public static let common: [ActionReason] = [
        .offline, .limit, .notAllowed, .noData, .server, .timeout, .busy, .notSignedIn, .unavailable, .cancelled, .unknown,
    ]
}

public struct ActionID: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = ActionCode.normalized(rawValue)
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public init(stringLiteral value: String) {
        self.init(rawValue: value)
    }

    public var description: String { rawValue }
}

public enum ActionCode {
    public static let maxLength = 40

    public static func isValid(_ code: String) -> Bool {
        guard let first = code.unicodeScalars.first, code.unicodeScalars.count <= maxLength, ("a"..."z").contains(first) else { return false }
        return code.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }

    static func normalized(_ code: String) -> String {
        if isValid(code) { return code }
        var characters = code.lowercased().unicodeScalars.map { scalar -> Character in
            ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) ? Character(scalar) : "_"
        }
        if let first = characters.first, !("a"..."z").contains(first) { characters.insert("x", at: 0) }
        let text = String(characters.prefix(maxLength))
        return text.isEmpty ? "unknown" : text
    }
}
