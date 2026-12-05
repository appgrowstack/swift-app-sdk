import Foundation

public protocol AccountDeletion: Sendable {
    func deleteAccount(of user: AuthUser, appleAuthorizationCode: String?) async throws
}
