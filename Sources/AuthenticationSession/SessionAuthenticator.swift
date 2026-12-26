import Foundation
import Authentication

public enum AnonymousSessions: Sendable, Equatable {
    case enabled
    case disabled
}

public final class SessionAuthenticator: Authenticator {
    let deviceSession: DeviceSession
    private let accountDeletionPath: String

    public init(
        baseURL: URL,
        installID: @escaping @Sendable () -> String,
        store: any SessionStore = KeychainSessionStore(),
        legacySource: (any LegacySessionSource)? = nil,
        anonymous: AnonymousSessions = .enabled,
        accountDeletionPath: String = "v1/account",
        urlSession: URLSession = .shared,
        requestTimeout: TimeInterval = 20
    ) {
        self.deviceSession = DeviceSession(
            store: store,
            server: SessionServer(baseURL: baseURL, urlSession: urlSession, requestTimeout: requestTimeout),
            installID: installID,
            legacySource: legacySource,
            anonymous: anonymous
        )
        self.accountDeletionPath = accountDeletionPath
    }

    public var tokenProvider: SessionTokenProvider {
        SessionTokenProvider(deviceSession: deviceSession)
    }

    @discardableResult
    public func establishSession() async throws -> AuthUser {
        try await deviceSession.establish().user.authUser
    }

    public func currentUser() async -> AuthUser? {
        try? await deviceSession.current()?.user.authUser
    }

    public func person() async -> AuthSession.Person? {
        try? await deviceSession.current()?.person
    }

    public func userToken() async throws -> String? {
        try await deviceSession.userToken()
    }

    public func signIn(with credential: AuthCredential) async throws -> AuthUser {
        if credential.provider == .anonymous {
            return try await establishSession()
        }
        return try await Self.namingDeletion {
            try await deviceSession.signIn(with: credential).user.authUser
        }
    }

    public func signInExisting(with credential: AuthCredential) async throws -> AuthUser? {
        try await Self.namingDeletion {
            try await deviceSession.signInExisting(with: credential)?.user.authUser
        }
    }

    public func findExisting(with credential: AuthCredential) async throws -> PendingAccountSwitch? {
        try await Self.namingDeletion {
            try await deviceSession.findExisting(with: credential).map {
                PendingAccountSwitch(session: $0, deviceSession: deviceSession)
            }
        }
    }

    public func link(with credential: AuthCredential) async throws -> AuthUser {
        do {
            return try await deviceSession.link(credential).user.authUser
        } catch let error as AuthError {
            throw error
        } catch let error as ProtectedDataUnavailable {
            throw error
        } catch let error as SessionServerError where error.isAccountDeleted {
            throw AuthError.accountDeleted
        } catch let error as SessionServerError where error.status == 409 {
            throw AuthError.credentialAlreadyInUse(CredentialCollision(credential: credential))
        } catch {
            throw AuthError.linkFailed(error)
        }
    }

    public func unlink(_ provider: AuthProviderID) async throws -> AuthUser {
        try await Self.namingDeletion {
            try await deviceSession.unlink(provider).user.authUser
        }
    }

    public func signIn(resolving collision: CredentialCollision) async throws -> AuthUser {
        let owner: AuthUser?
        do {
            owner = try await signInExisting(with: collision.credential)
        } catch let error as SessionServerError where error.status == 401 {
            throw AuthError.credentialAlreadyInUse(collision)
        }
        guard let owner else { throw AuthError.credentialAlreadyInUse(collision) }
        return owner
    }

    public func signOut() async throws {
        try await deviceSession.signOut()
    }

    public func deleteAccount(appleAuthorizationCode: String?) async throws {
        try await deviceSession.deleteAccount(path: accountDeletionPath, appleAuthorizationCode: appleAuthorizationCode)
    }

    public func authStateChanges() -> AsyncStream<AuthUser?> {
        let deviceSession = self.deviceSession
        return AsyncStream { continuation in
            let id = UUID()
            continuation.onTermination = { _ in
                Task { await deviceSession.stopObserving(id) }
            }
            Task { await deviceSession.observe(id, continuation) }
        }
    }

    private static func namingDeletion<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as SessionServerError where error.isAccountDeleted {
            throw AuthError.accountDeleted
        }
    }
}
