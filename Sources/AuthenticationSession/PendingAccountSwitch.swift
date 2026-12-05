import Foundation
import Authentication

public struct PendingAccountSwitch: Sendable {
    let session: AuthSession
    let deviceSession: DeviceSession

    public var user: AuthUser { session.user.authUser }

    @discardableResult
    public func commit() async throws -> AuthUser {
        try await deviceSession.commitSwitch(to: session)
        return user
    }

    public func cancel() async {
        await deviceSession.discardFound(session)
    }
}
