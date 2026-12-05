import Foundation
import Security
import Authentication

public struct KeychainSessionStore: SessionStore {
    public struct Failure: Error, Equatable, Sendable {
        public let status: OSStatus
    }

    public struct UndecodableItem: Error, Equatable, Sendable {
        public let reason: String
    }

    private let service: String
    private let account: String
    private let accessGroup: String?
    private let protectedData: any ProtectedDataAvailability

    public init(
        service: String = "AuthenticationSession",
        account: String = "session",
        accessGroup: String? = nil,
        protectedData: any ProtectedDataAvailability = KeychainProtectedDataProbe()
    ) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.protectedData = protectedData
    }

    public func load() throws -> AuthSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else {
                throw UndecodableItem(reason: "the item holds no data")
            }
            do {
                return try JSONDecoder().decode(AuthSession.self, from: data)
            } catch {
                throw UndecodableItem(reason: String(describing: error))
            }
        case errSecItemNotFound:
            guard protectedData.isAvailable else { throw ProtectedDataUnavailable(status: status) }
            return nil
        default:
            throw Self.failure(status)
        }
    }

    public func save(_ session: AuthSession) throws {
        let data = try JSONEncoder().encode(session)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updated = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        switch updated {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            let added = SecItemAdd(baseQuery.merging(attributes) { _, new in new } as CFDictionary, nil)
            guard added == errSecSuccess else { throw Self.failure(added) }
        default:
            throw Self.failure(updated)
        }
    }

    public func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Self.failure(status)
        }
    }

    private static func failure(_ status: OSStatus) -> any Error {
        status == errSecInteractionNotAllowed ? ProtectedDataUnavailable(status: status) : Failure(status: status)
    }

    private var baseQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }
}
