import Foundation
import Authentication

actor DeviceSession {
    static let refreshMargin: TimeInterval = 5 * 60

    private let store: any SessionStore
    private let server: SessionServer
    private let installID: @Sendable () -> String
    private let legacySource: (any LegacySessionSource)?
    private let anonymous: AnonymousSessions

    private var cached: AuthSession?
    private var isLoaded = false
    private var generation = 0
    private var refreshing: Task<AuthSession, any Error>?
    private var establishing: Task<AuthSession, any Error>?
    private var observers: [UUID: AsyncStream<AuthUser?>.Continuation] = [:]
    private var announcedUserID: String?

    init(
        store: any SessionStore,
        server: SessionServer,
        installID: @escaping @Sendable () -> String,
        legacySource: (any LegacySessionSource)?,
        anonymous: AnonymousSessions
    ) {
        self.store = store
        self.server = server
        self.installID = installID
        self.legacySource = legacySource
        self.anonymous = anonymous
    }

    func current() throws -> AuthSession? {
        if !isLoaded {
            cached = try store.load()
            isLoaded = true
            announceIfChanged()
        }
        return cached
    }

    func validSession(forceRefresh: Bool) async throws -> AuthSession? {
        guard let session = try current() else { return nil }
        let remaining = session.accessTokenExpiresAt.timeIntervalSinceNow
        if !forceRefresh, remaining > Self.refreshMargin { return session }
        do {
            return try await refreshed()
        } catch let error as AuthError {
            throw error
        } catch {
            guard !forceRefresh, remaining > 0 else { throw error }
            return session
        }
    }

    func userToken() async throws -> String? {
        do {
            guard let session = try await validSession(forceRefresh: false) else { return nil }
            if let token = Self.userToken(of: session, lasting: Self.refreshMargin) { return token }
            _ = try await validSession(forceRefresh: true)
        } catch {
            if let token = try Self.userToken(of: current(), lasting: 0) { return token }
            switch error {
            case let error as AuthError where error.code == .notAuthenticated || error.code == .accountDeleted: return nil
            case SessionServerError.unreachable(let reason): throw reason
            default: throw error
            }
        }
        return try Self.userToken(of: current(), lasting: 0)
    }

    private static func userToken(of session: AuthSession?, lasting margin: TimeInterval) -> String? {
        guard let token = session?.person?.userToken, token.expiresAt.timeIntervalSinceNow > margin else { return nil }
        return token.value
    }

    func establish() async throws -> AuthSession {
        if let establishing { return try await establishing.value }
        let task = Task { try await self.performEstablish() }
        establishing = task
        defer { establishing = nil }
        return try await task.value
    }

    private func performEstablish() async throws -> AuthSession {
        if let stored = try current() {
            do {
                if let valid = try await validSession(forceRefresh: false) { return valid }
            } catch let error as AuthError where error.code == .notAuthenticated || error.code == .accountDeleted {
            } catch {
                return stored
            }
        }

        if let legacySource {
            do {
                if let exchanged = try await exchangeLegacySession(from: legacySource) { return exchanged }
            } catch let error as SessionServerError where error.isAccountDeleted || error.isLegacyCredentialRejected {
                try? await legacySource.discard()
            } catch let error as ProtectedDataUnavailable {
                throw error
            } catch {
                throw AuthError.sessionExchangeFailed(error)
            }
        }

        guard anonymous == .enabled else { throw AuthError.notAuthenticated }
        let session = try await server.startAnonymous(installID: installID())
        try replace(with: session)
        return session
    }

    private func exchangeLegacySession(from source: any LegacySessionSource) async throws -> AuthSession? {
        guard let credential = try await source.legacyCredential() else { return nil }
        let session = try await server.exchangeLegacy(credential, installID: installID())
        try replace(with: session)
        try? await source.discard()
        return session
    }

    func signIn(with credential: AuthCredential) async throws -> AuthSession {
        let session = try await server.exchange(credential, mode: .linkOrSignIn, installID: installID(), bearer: nil)
        try await switchTo(session)
        return session
    }

    func signInExisting(with credential: AuthCredential) async throws -> AuthSession? {
        guard let session = try await existing(credential, bearer: await bearerToJoin()) else { return nil }
        try await commitSwitch(to: session)
        return session
    }

    private func bearerToJoin() async -> String? {
        guard let session = try? current() else { return nil }
        let remaining = session.accessTokenExpiresAt.timeIntervalSinceNow
        if remaining > Self.refreshMargin { return session.accessToken }
        if let fresh = try? await refreshed(keepingRejected: true) { return fresh.accessToken }
        return remaining > 0 ? session.accessToken : nil
    }

    func findExisting(with credential: AuthCredential) async throws -> AuthSession? {
        try await existing(credential, bearer: nil)
    }

    private func existing(_ credential: AuthCredential, bearer: String?) async throws -> AuthSession? {
        do {
            return try await server.exchange(credential, mode: .signInExisting, installID: installID(), bearer: bearer)
        } catch let error as SessionServerError where error.status == 404 {
            return nil
        }
    }

    func commitSwitch(to session: AuthSession) async throws {
        try await switchTo(session)
    }

    func discardFound(_ session: AuthSession) async {
        try? await server.signOut(bearer: session.accessToken)
    }

    private func switchTo(_ session: AuthSession) async throws {
        let previous = try current()
        try replace(with: session)
        if let previous, previous.user.id != session.user.id {
            try? await server.signOut(bearer: previous.accessToken)
        }
    }

    func unlink(_ provider: AuthProviderID) async throws -> AuthSession {
        guard let valid = try await validSession(forceRefresh: false) else {
            throw AuthError.notAuthenticated
        }
        let startedAt = generation
        let user = try await server.unlink(provider, bearer: valid.accessToken)
        guard generation == startedAt, let latest = try current() else { throw AuthError.notAuthenticated }
        let session = AuthSession(
            user: user,
            accessToken: latest.accessToken,
            accessTokenExpiresAt: latest.accessTokenExpiresAt,
            refreshToken: latest.refreshToken,
            person: latest.person
        )
        try replace(with: session)
        return session
    }

    func link(_ credential: AuthCredential) async throws -> AuthSession {
        guard let valid = try await validSession(forceRefresh: false) else {
            throw AuthError.notAuthenticated
        }
        let startedAt = generation
        let session = try await server.exchange(credential, mode: .linkOrSignIn, installID: installID(), bearer: valid.accessToken)
            .keepingPerson(of: valid)
        guard generation == startedAt else { throw AuthError.notAuthenticated }
        try replace(with: session)
        return session
    }

    func signOut() async throws {
        let accessToken: String?
        do {
            accessToken = try current()?.accessToken
        } catch is KeychainSessionStore.UndecodableItem {
            accessToken = nil
        }
        try replace(with: nil)
        try? await legacySource?.discard()
        if let accessToken {
            try? await server.signOut(bearer: accessToken)
        }
    }

    func deleteAccount(path: String, appleAuthorizationCode: String?) async throws {
        do {
            guard let valid = try await validSession(forceRefresh: false) else {
                throw AuthError.notAuthenticated
            }
            try await server.deleteAccount(path: path, bearer: valid.accessToken, appleAuthorizationCode: appleAuthorizationCode)
        } catch let error as AuthError where error.code == .accountDeleted {
        } catch let error as SessionServerError where error.isAccountDeleted {
        }
        try replace(with: nil)
        try? await legacySource?.discard()
    }

    private func refreshed(keepingRejected: Bool = false) async throws -> AuthSession {
        if let refreshing { return try await refreshing.value }
        let task = Task { try await self.performRefresh(keepingRejected: keepingRejected) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func performRefresh(keepingRejected: Bool) async throws -> AuthSession {
        guard let session = try current() else { throw AuthError.notAuthenticated }
        let startedAt = generation
        let fresh: AuthSession
        do {
            fresh = try await server.refresh(refreshToken: session.refreshToken).keepingPerson(of: session)
        } catch let error as SessionServerError where error.status == 401 || error.isAccountDeleted {
            if generation == startedAt, !keepingRejected {
                guard try storeStillHolds(session) else { return try latestOrSignedOut() }
                try replace(with: nil)
            }
            throw error.isAccountDeleted ? AuthError.accountDeleted : AuthError.notAuthenticated
        }
        guard generation == startedAt, try storeStillHolds(session) else { return try latestOrSignedOut() }
        try replace(with: fresh)
        return fresh
    }

    private func storeStillHolds(_ session: AuthSession) throws -> Bool {
        let stored = try store.load()
        guard stored?.refreshToken != session.refreshToken else { return true }
        cached = stored
        isLoaded = true
        generation += 1
        announceIfChanged()
        return false
    }

    private func latestOrSignedOut() throws -> AuthSession {
        guard let latest = try current() else { throw AuthError.notAuthenticated }
        return latest
    }

    private func replace(with session: AuthSession?) throws {
        if let session {
            try store.save(session)
        } else {
            try store.clear()
        }
        cached = session
        isLoaded = true
        generation += 1
        announceIfChanged()
    }

    private func announceIfChanged() {
        guard cached?.user.id != announcedUserID else { return }
        announcedUserID = cached?.user.id
        broadcast(cached?.user.authUser)
    }

    func observe(_ id: UUID, _ continuation: AsyncStream<AuthUser?>.Continuation) {
        let user = (try? current())?.user.authUser
        observers[id] = continuation
        continuation.yield(user)
    }

    func stopObserving(_ id: UUID) {
        observers[id] = nil
    }

    private func broadcast(_ user: AuthUser?) {
        for continuation in observers.values {
            continuation.yield(user)
        }
    }
}
