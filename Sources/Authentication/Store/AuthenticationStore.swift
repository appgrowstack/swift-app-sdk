import Foundation
import Observation

@MainActor
@Observable
public final class AuthenticationStore {
    public private(set) var state: AuthenticationState = .checking

    @ObservationIgnored private let authenticator: any Authenticator
    @ObservationIgnored private let credentialProviders: [AuthProviderID: any CredentialProvider]

    @ObservationIgnored private var observationTask: Task<Void, Never>?

    public init(
        authenticator: any Authenticator,
        credentialProviders: [any CredentialProvider] = []
    ) {
        self.authenticator = authenticator
        self.credentialProviders = Dictionary(
            credentialProviders.map { ($0.providerID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        startObservingAuthState()
    }

    public func stopObserving() {
        observationTask?.cancel()
        observationTask = nil
    }

    public func signIn(using providerID: AuthProviderID) async throws {
        guard let provider = credentialProviders[providerID] else {
            throw AuthError.unsupportedProvider(providerID)
        }
        let credential = try await acquireCredential(from: provider)
        try await signIn(with: credential)
    }

    public func signIn(with credential: AuthCredential) async throws {
        do {
            _ = try await authenticator.signIn(with: credential)
        } catch let error as ProtectedDataUnavailable {
            throw error
        } catch {
            let authError = Self.exchangeFailure(error)
            state = .error(authError)
            throw authError
        }
    }

    public func link(using providerID: AuthProviderID) async throws {
        guard let provider = credentialProviders[providerID] else {
            throw AuthError.unsupportedProvider(providerID)
        }
        let credential = try await acquireCredential(from: provider)
        try await link(with: credential)
    }

    public func link(with credential: AuthCredential) async throws {
        let linked: AuthUser
        do {
            linked = try await authenticator.link(with: credential)
        } catch let error as AuthError {
            throw error
        } catch let error as ProtectedDataUnavailable {
            throw error
        } catch {
            throw AuthError.linkFailed(error)
        }
        if case .authenticated(let current) = state, current.id == linked.id {
            state = .authenticated(linked)
        }
    }

    public func unlink(_ provider: AuthProviderID) async throws {
        let unlinked = try await authenticator.unlink(provider)
        if case .authenticated(let current) = state, current.id == unlinked.id {
            state = .authenticated(unlinked)
        }
    }

    @discardableResult
    public func signInExisting(using providerID: AuthProviderID) async throws -> Bool {
        guard let provider = credentialProviders[providerID] else {
            throw AuthError.unsupportedProvider(providerID)
        }
        let credential = try await acquireCredential(from: provider)
        do {
            return try await authenticator.signInExisting(with: credential) != nil
        } catch {
            throw Self.exchangeFailure(error)
        }
    }

    public func signIn(resolving collision: CredentialCollision) async throws {
        do {
            _ = try await authenticator.signIn(resolving: collision)
            return
        } catch AuthError.credentialAlreadyInUse {
        } catch {
            throw Self.exchangeFailure(error)
        }

        guard let provider = credentialProviders[collision.provider] else {
            throw AuthError.unsupportedProvider(collision.provider)
        }
        let fresh = try await acquireCredential(from: provider)
        do {
            _ = try await authenticator.signIn(with: fresh)
        } catch {
            throw Self.exchangeFailure(error)
        }
    }

    private static func exchangeFailure(_ error: any Error) -> any Error {
        if error is ProtectedDataUnavailable { return error }
        if let authError = error as? AuthError,
           authError.code == .accountExistsWithDifferentProvider || authError.code == .accountDeleted {
            return authError
        }
        return AuthError.sessionExchangeFailed(error)
    }

    public func signOut() async throws {
        do {
            try await authenticator.signOut()
        } catch let error as ProtectedDataUnavailable {
            throw error
        } catch {
            throw AuthError.signOutFailed(error)
        }
    }

    public func deleteAccount() async throws {
        let appleAuthorizationCode = try await appleAuthorizationCodeForDeletion()
        do {
            try await authenticator.deleteAccount(appleAuthorizationCode: appleAuthorizationCode)
        } catch let error as ProtectedDataUnavailable {
            throw error
        } catch {
            throw AuthError.deleteAccountFailed(error)
        }
    }

    private func appleAuthorizationCodeForDeletion() async throws -> String? {
        guard let user = await authenticator.currentUser(),
              user.providerIDs.contains(.apple),
              let apple = credentialProviders[.apple] else { return nil }
        do {
            return try await apple.acquireCredential().authorizationCode
        } catch let error as AuthError where error.code == .cancelled {
            throw error
        } catch {
            throw AuthError.deleteAccountFailed(error)
        }
    }

    private func acquireCredential(from provider: any CredentialProvider) async throws -> AuthCredential {
        do {
            return try await provider.acquireCredential()
        } catch let error as AuthError {
            throw error
        } catch {
            throw AuthError.credentialAcquisitionFailed(error)
        }
    }

    private func startObservingAuthState() {
        let stream = authenticator.authStateChanges()
        observationTask = Task { @MainActor [weak self] in
            for await user in stream {
                guard let self else { break }
                self.handleAuthStateChange(user)
            }
        }
    }

    private func handleAuthStateChange(_ user: AuthUser?) {
        state = user.map(AuthenticationState.authenticated) ?? .unauthenticated
    }
}
