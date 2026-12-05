import Foundation

public protocol AuthTokenProviding: Sendable {
    func token(forceRefresh: Bool) async throws -> String?
}

extension AuthTokenProviding {
    public func token() async throws -> String? {
        try await token(forceRefresh: false)
    }

    public func requiredToken(forceRefresh: Bool = false) async throws -> String {
        guard let token = try await token(forceRefresh: forceRefresh) else {
            throw AuthError.notAuthenticated
        }
        return token
    }

    public var tokenSource: @Sendable (_ forceRefresh: Bool) async throws -> String {
        { forceRefresh in try await self.requiredToken(forceRefresh: forceRefresh) }
    }
}
