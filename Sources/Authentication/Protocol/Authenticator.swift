import Foundation

public protocol Authenticator: Sendable {
    func currentUser() async -> AuthUser?

    func signIn(with credential: AuthCredential) async throws -> AuthUser

    func link(with credential: AuthCredential) async throws -> AuthUser

    func unlink(_ provider: AuthProviderID) async throws -> AuthUser

    func signInExisting(with credential: AuthCredential) async throws -> AuthUser?

    func signIn(resolving collision: CredentialCollision) async throws -> AuthUser

    func signOut() async throws

    func deleteAccount(appleAuthorizationCode: String?) async throws

    func authStateChanges() -> AsyncStream<AuthUser?>
}
