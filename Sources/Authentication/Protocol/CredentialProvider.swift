import Foundation

public protocol CredentialProvider: Sendable {
    var providerID: AuthProviderID { get }

    func acquireCredential() async throws -> AuthCredential
}
