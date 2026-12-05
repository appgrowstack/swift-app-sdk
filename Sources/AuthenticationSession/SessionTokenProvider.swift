import Foundation
import Authentication

public struct SessionTokenProvider: AuthTokenProviding {
    let deviceSession: DeviceSession

    public func token(forceRefresh: Bool) async throws -> String? {
        try await deviceSession.validSession(forceRefresh: forceRefresh)?.accessToken
    }
}
