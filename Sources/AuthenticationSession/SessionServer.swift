import Foundation
import Authentication

public enum SessionServerError: Error, Equatable, Sendable {
    case unreachable(URLError)
    case rejected(status: Int, reason: String?)
    case malformedResponse

    public var status: Int? {
        if case .rejected(let status, _) = self { return status }
        return nil
    }

    var isAccountDeleted: Bool { status == 410 }

    public var isLegacyCredentialRejected: Bool {
        self == .rejected(status: 401, reason: "legacy_credential_rejected")
    }

}

public enum SessionCredentialError: Error, Equatable, Sendable {
    case invalidCredential(AuthProviderID)
}

struct SessionServer: Sendable {
    let baseURL: URL
    let urlSession: URLSession
    let requestTimeout: TimeInterval

    func startAnonymous(installID: String) async throws -> AuthSession {
        try await session(from: post("v1/auth/anonymous", body: ["installId": installID]))
    }

    func refresh(refreshToken: String) async throws -> AuthSession {
        try await session(from: post("v1/auth/refresh", body: ["refreshToken": refreshToken]))
    }

    enum ExchangeMode: String {
        case linkOrSignIn = "link_or_sign_in"
        case signInExisting = "sign_in_existing"
    }

    func exchange(
        _ credential: AuthCredential,
        mode: ExchangeMode,
        installID: String,
        bearer: String?
    ) async throws -> AuthSession {
        guard let idToken = credential.idToken else {
            throw SessionCredentialError.invalidCredential(credential.provider)
        }
        let path: String
        var body: [String: String]
        switch credential.provider {
        case .apple:
            path = "v1/auth/apple"
            body = ["identityToken": idToken, "installId": installID, "mode": mode.rawValue]
        case .google:
            path = "v1/auth/google"
            body = ["idToken": idToken, "installId": installID, "mode": mode.rawValue]
        default:
            throw SessionCredentialError.invalidCredential(credential.provider)
        }
        body["nonce"] = credential.rawNonce
        return try await session(from: post(path, body: body, bearer: bearer))
    }

    func exchangeLegacy(_ credential: LegacyCredential, installID: String) async throws -> AuthSession {
        let body: [String: String]
        switch credential {
        case .firebaseIDToken(let idToken):
            body = ["idToken": idToken, "installId": installID]
        case .firebaseRefreshToken(let refreshToken):
            body = ["refreshToken": refreshToken, "installId": installID]
        }
        return try await session(from: post("v1/auth/firebase", body: body))
    }

    func unlink(_ provider: AuthProviderID, bearer: String) async throws -> AuthSession.User {
        let data = try await send("DELETE", "v1/auth/identities/\(provider.rawValue)", body: [:], bearer: bearer)
        do {
            return try JSONDecoder().decode(AuthSession.User.self, from: data)
        } catch {
            throw SessionServerError.malformedResponse
        }
    }

    func signOut(bearer: String) async throws {
        _ = try await post("v1/auth/sign-out", body: [:], bearer: bearer)
    }

    func deleteAccount(path: String, bearer: String, appleAuthorizationCode: String?) async throws {
        var body: [String: String] = [:]
        body["appleAuthorizationCode"] = appleAuthorizationCode
        _ = try await send("DELETE", path, body: body, bearer: bearer)
    }

    private func post(_ path: String, body: [String: String], bearer: String? = nil) async throws -> Data {
        try await send("POST", path, body: body, bearer: bearer)
    }

    private func send(_ method: String, _ path: String, body: [String: String], bearer: String?) async throws -> Data {
        var request = URLRequest(url: baseURL.appending(path: path), timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request, delegate: RefusingRedirects.shared)
        } catch let error as URLError {
            throw SessionServerError.unreachable(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw SessionServerError.malformedResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let reason = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.reason
            throw SessionServerError.rejected(status: http.statusCode, reason: reason)
        }
        return data
    }

    private final class RefusingRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        static let shared = RefusingRedirects()

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            nil
        }
    }

    private func session(from data: Data) throws -> AuthSession {
        do {
            return try JSONDecoder().decode(AuthSession.self, from: data)
        } catch {
            throw SessionServerError.malformedResponse
        }
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable {
            let reason: String?
        }
        let error: Detail
    }
}
