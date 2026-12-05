import Foundation
@testable import Authentication

@MainActor
final class MockAuthenticator: Authenticator {
    var stubbedUser: AuthUser
    var signInError: (any Error)?
    var signOutError: (any Error)?
    var deleteError: (any Error)?
    var linkedUser: AuthUser?
    var linkError: (any Error)?
    var resolvedUser: AuthUser?
    var resolveError: (any Error)?
    var unlinkedUser: AuthUser?
    var existingUser: AuthUser?
    var existingError: (any Error)?
    var storedUser: AuthUser?

    private(set) var signInCallCount = 0
    private(set) var signedInCredentials: [AuthCredential] = []
    private(set) var signOutCallCount = 0
    private(set) var deleteCallCount = 0
    private(set) var deletedWithAppleCodes: [String?] = []
    private(set) var linkedCredentials: [AuthCredential] = []
    private(set) var resolveCallCount = 0
    private(set) var unlinkedProviders: [AuthProviderID] = []
    private(set) var existingCredentials: [AuthCredential] = []

    private let continuation: AsyncStream<AuthUser?>.Continuation
    private let stream: AsyncStream<AuthUser?>

    init(stubbedUser: AuthUser = AuthUser(id: "user-1")) {
        self.stubbedUser = stubbedUser
        (stream, continuation) = AsyncStream<AuthUser?>.makeStream()
    }

    func currentUser() async -> AuthUser? { storedUser }

    func signIn(with credential: AuthCredential) async throws -> AuthUser {
        signInCallCount += 1
        signedInCredentials.append(credential)
        if let signInError { throw signInError }
        continuation.yield(stubbedUser)
        return stubbedUser
    }

    func link(with credential: AuthCredential) async throws -> AuthUser {
        linkedCredentials.append(credential)
        if let linkError { throw linkError }
        guard let linkedUser else { throw AuthError.notAuthenticated }
        return linkedUser
    }

    func unlink(_ provider: AuthProviderID) async throws -> AuthUser {
        unlinkedProviders.append(provider)
        guard let unlinkedUser else { throw AuthError.notAuthenticated }
        return unlinkedUser
    }

    func signInExisting(with credential: AuthCredential) async throws -> AuthUser? {
        existingCredentials.append(credential)
        if let existingError { throw existingError }
        if let existingUser { continuation.yield(existingUser) }
        return existingUser
    }

    func signIn(resolving collision: CredentialCollision) async throws -> AuthUser {
        resolveCallCount += 1
        if let resolveError { throw resolveError }
        guard let resolvedUser else { throw AuthError.credentialAlreadyInUse(collision) }
        continuation.yield(resolvedUser)
        return resolvedUser
    }

    func signOut() async throws {
        signOutCallCount += 1
        if let signOutError { throw signOutError }
        continuation.yield(nil)
    }

    func deleteAccount(appleAuthorizationCode: String?) async throws {
        deleteCallCount += 1
        deletedWithAppleCodes.append(appleAuthorizationCode)
        if let deleteError { throw deleteError }
        continuation.yield(nil)
    }

    nonisolated func authStateChanges() -> AsyncStream<AuthUser?> { stream }

    func emit(_ user: AuthUser?) {
        continuation.yield(user)
    }
}

final class MockCredentialProvider: CredentialProvider, @unchecked Sendable {
    let providerID: AuthProviderID
    var result: Result<AuthCredential, any Error>
    private(set) var acquireCallCount = 0

    init(providerID: AuthProviderID, result: Result<AuthCredential, any Error>? = nil) {
        self.providerID = providerID
        self.result = result ?? .success(AuthCredential(provider: providerID, idToken: "token"))
    }

    func acquireCredential() async throws -> AuthCredential {
        acquireCallCount += 1
        return try result.get()
    }
}

final class MockTokenProvider: AuthTokenProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let cached: String?
    private let refreshed: String?
    private var _requests: [Bool] = []

    var requests: [Bool] { lock.withLock { _requests } }

    init(cached: String?, refreshed: String?) {
        self.cached = cached
        self.refreshed = refreshed
    }

    func token(forceRefresh: Bool) async throws -> String? {
        lock.withLock { _requests.append(forceRefresh) }
        return forceRefresh ? refreshed : cached
    }
}

struct TestError: Error, Equatable {
    let label: String
    init(_ label: String = "test") { self.label = label }
}
