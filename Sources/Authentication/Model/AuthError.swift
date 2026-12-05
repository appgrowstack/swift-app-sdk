import Foundation

public enum AuthError: Error {
    case cancelled
    case unsupportedProvider(AuthProviderID)
    case credentialAcquisitionFailed(any Error)
    case sessionExchangeFailed(any Error)
    case sessionExpired(any Error)
    case notPermitted(any Error)
    case signOutFailed(any Error)
    case deleteAccountFailed(any Error)
    case credentialAlreadyInUse(CredentialCollision)
    case linkFailed(any Error)
    case accountExistsWithDifferentProvider(provider: AuthProviderID, email: String?)
    case accountDeleted
    case notAuthenticated
    case configuration(String)
}

extension AuthError {
    public enum Code: Equatable, Sendable {
        case cancelled
        case unsupportedProvider
        case credentialAcquisitionFailed
        case sessionExchangeFailed
        case sessionExpired
        case notPermitted
        case signOutFailed
        case deleteAccountFailed
        case credentialAlreadyInUse
        case linkFailed
        case accountExistsWithDifferentProvider
        case accountDeleted
        case notAuthenticated
        case configuration
    }

    public var code: Code {
        switch self {
        case .cancelled: .cancelled
        case .unsupportedProvider: .unsupportedProvider
        case .credentialAcquisitionFailed: .credentialAcquisitionFailed
        case .sessionExchangeFailed: .sessionExchangeFailed
        case .sessionExpired: .sessionExpired
        case .notPermitted: .notPermitted
        case .signOutFailed: .signOutFailed
        case .deleteAccountFailed: .deleteAccountFailed
        case .credentialAlreadyInUse: .credentialAlreadyInUse
        case .linkFailed: .linkFailed
        case .accountExistsWithDifferentProvider: .accountExistsWithDifferentProvider
        case .accountDeleted: .accountDeleted
        case .notAuthenticated: .notAuthenticated
        case .configuration: .configuration
        }
    }
}
