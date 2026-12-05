import Foundation
import AuthenticationServices
import Authentication

public final class AppleCredentialProvider: CredentialProvider, @unchecked Sendable {
    public let providerID = AuthProviderID.apple
    private let requestedScopes: [ASAuthorization.Scope]

    public init(requestedScopes: [ASAuthorization.Scope] = [.fullName, .email]) {
        self.requestedScopes = requestedScopes
    }

    public func acquireCredential() async throws -> AuthCredential {
        let rawNonce = Nonce.randomNonceString()
        let hashedNonce = Nonce.sha256(rawNonce)
        let scopes = requestedScopes
        return try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                let driver = AppleAuthorizationDriver(rawNonce: rawNonce, continuation: continuation)
                driver.start(requestedScopes: scopes, hashedNonce: hashedNonce)
            }
        }
    }
}

@MainActor
private final class AppleAuthorizationDriver: NSObject {
    private let rawNonce: String
    private var continuation: CheckedContinuation<AuthCredential, any Error>?
    private var retainSelf: AppleAuthorizationDriver?

    init(rawNonce: String, continuation: CheckedContinuation<AuthCredential, any Error>) {
        self.rawNonce = rawNonce
        self.continuation = continuation
    }

    func start(requestedScopes: [ASAuthorization.Scope], hashedNonce: String) {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = requestedScopes
        request.nonce = hashedNonce

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        retainSelf = self
        controller.performRequests()
    }

    private func finish(_ result: Result<AuthCredential, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
        retainSelf = nil
    }
}

extension AppleAuthorizationDriver: ASAuthorizationControllerDelegate {
    nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        MainActor.assumeIsolated {
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let credentialValue = AppleCredentialMapper.credential(
                    identityToken: credential.identityToken,
                    authorizationCode: credential.authorizationCode,
                    rawNonce: rawNonce,
                    fullName: credential.fullName
                )
            else {
                finish(.failure(AuthError.credentialAcquisitionFailed(
                    AppleAuthorizationError.missingIdentityToken
                )))
                return
            }
            finish(.success(credentialValue))
        }
    }

    nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: any Error
    ) {
        MainActor.assumeIsolated {
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                finish(.failure(AuthError.cancelled))
            } else {
                finish(.failure(AuthError.credentialAcquisitionFailed(error)))
            }
        }
    }
}

extension AppleAuthorizationDriver: ASAuthorizationControllerPresentationContextProviding {
    nonisolated func presentationAnchor(
        for controller: ASAuthorizationController
    ) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            PresentationAnchorProvider.anchor()
        }
    }
}

enum AppleAuthorizationError: Error {
    case missingIdentityToken
}
