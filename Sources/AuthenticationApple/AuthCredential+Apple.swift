import Foundation
import Authentication

public extension AuthCredential {
    static func apple(
        idToken: String,
        rawNonce: String,
        fullName: PersonName? = nil
    ) -> AuthCredential {
        AuthCredential(
            provider: .apple,
            idToken: idToken,
            accessToken: nil,
            rawNonce: rawNonce,
            fullName: fullName
        )
    }

    static func apple(
        idToken: String,
        rawNonce: String,
        fullName: PersonName? = nil,
        authorizationCode: String?
    ) -> AuthCredential {
        AuthCredential(
            provider: .apple,
            idToken: idToken,
            accessToken: nil,
            rawNonce: rawNonce,
            fullName: fullName,
            authorizationCode: authorizationCode
        )
    }
}

enum AppleCredentialMapper {
    static func credential(
        identityToken: Data?,
        authorizationCode: Data?,
        rawNonce: String,
        fullName: PersonNameComponents?
    ) -> AuthCredential? {
        guard let identityToken, let idToken = String(data: identityToken, encoding: .utf8) else {
            return nil
        }
        return .apple(
            idToken: idToken,
            rawNonce: rawNonce,
            fullName: PersonName(components: fullName),
            authorizationCode: authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        )
    }
}
