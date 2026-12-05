import Foundation

public struct AuthCredential: Sendable, Equatable {
    public let provider: AuthProviderID

    public let idToken: String?

    public let accessToken: String?

    public let rawNonce: String?

    public let fullName: PersonName?

    public let authorizationCode: String?

    public init(
        provider: AuthProviderID,
        idToken: String? = nil,
        accessToken: String? = nil,
        rawNonce: String? = nil,
        fullName: PersonName? = nil
    ) {
        self.provider = provider
        self.idToken = idToken
        self.accessToken = accessToken
        self.rawNonce = rawNonce
        self.fullName = fullName
        self.authorizationCode = nil
    }

    public init(
        provider: AuthProviderID,
        idToken: String? = nil,
        accessToken: String? = nil,
        rawNonce: String? = nil,
        fullName: PersonName? = nil,
        authorizationCode: String?
    ) {
        self.provider = provider
        self.idToken = idToken
        self.accessToken = accessToken
        self.rawNonce = rawNonce
        self.fullName = fullName
        self.authorizationCode = authorizationCode
    }

    public static let anonymous = AuthCredential(provider: .anonymous)
}

extension AuthCredential: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "AuthCredential(provider: \(provider.rawValue), idToken: \(Redacted.mark(idToken)), "
            + "accessToken: \(Redacted.mark(accessToken)), rawNonce: \(Redacted.mark(rawNonce)), "
            + "authorizationCode: \(Redacted.mark(authorizationCode)))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["provider": provider.rawValue, "secrets": "<redacted>"], displayStyle: .struct)
    }
}

private enum Redacted {
    static func mark(_ secret: String?) -> String {
        secret == nil ? "nil" : "<redacted>"
    }
}
