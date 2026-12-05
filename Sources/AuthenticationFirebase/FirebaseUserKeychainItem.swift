import Foundation
import Security
import Authentication

struct FirebaseUserKeychainItem: Sendable, Equatable {
    let service: String
    let userKey: String

    init(googleAppID: String, appName: String) {
        service = "firebase_auth_\(googleAppID)"
        userKey = "\(appName)_firebase_user"
    }

    var account: String { "firebase_auth_1_\(userKey)" }

    func read(from keychain: any KeychainItems) throws -> Data? {
        if let data = try keychain.data(service: service, account: account) { return data }
        return try keychain.data(service: nil, account: userKey)
    }

    func remove(from keychain: any KeychainItems) throws {
        try keychain.delete(service: service, account: account)
        try keychain.delete(service: nil, account: userKey)
    }
}

protocol KeychainItems: Sendable {
    func data(service: String?, account: String) throws -> Data?
    func delete(service: String?, account: String) throws
}

func keychainError(_ status: OSStatus) -> any Error {
    status == errSecInteractionNotAllowed
        ? ProtectedDataUnavailable(status: status)
        : FirebaseKeychainError.keychainFailed(status: status)
}

struct SystemKeychain: KeychainItems {
    func data(service: String?, account: String) throws -> Data? {
        var query = Self.query(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw FirebaseKeychainError.unexpectedArchive(reason: "the keychain item holds no data")
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw keychainError(status)
        }
    }

    func delete(service: String?, account: String) throws {
        let status = SecItemDelete(Self.query(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw keychainError(status)
        }
    }

    private static func query(service: String?, account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account
        ]
        if let service {
            query[kSecAttrService as String] = service
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }
}
