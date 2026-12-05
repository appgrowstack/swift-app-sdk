import Foundation

public struct CredentialCollision: Sendable, Equatable {
    public let credential: AuthCredential

    public let email: String?

    public var provider: AuthProviderID { credential.provider }

    public init(credential: AuthCredential, email: String? = nil) {
        self.credential = credential
        self.email = email
    }
}
