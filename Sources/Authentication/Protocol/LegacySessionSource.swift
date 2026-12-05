import Foundation

public enum LegacyCredential: Sendable, Equatable {
    case firebaseIDToken(String)
    case firebaseRefreshToken(String)
}

extension LegacyCredential: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        switch self {
        case .firebaseIDToken: "firebaseIDToken(<redacted>)"
        case .firebaseRefreshToken: "firebaseRefreshToken(<redacted>)"
        }
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: [description: "<redacted>"], displayStyle: .enum)
    }
}

public protocol LegacySessionSource: Sendable {
    func legacyCredential() async throws -> LegacyCredential?

    func discard() async throws
}
