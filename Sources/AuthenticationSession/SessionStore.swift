import Foundation

public protocol SessionStore: Sendable {
    func load() throws -> AuthSession?

    func save(_ session: AuthSession) throws

    func clear() throws
}

public final class InMemorySessionStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: AuthSession?

    public init(_ session: AuthSession? = nil) {
        self.session = session
    }

    public func load() throws -> AuthSession? {
        lock.withLock { session }
    }

    public func save(_ session: AuthSession) throws {
        lock.withLock { self.session = session }
    }

    public func clear() throws {
        lock.withLock { session = nil }
    }
}
