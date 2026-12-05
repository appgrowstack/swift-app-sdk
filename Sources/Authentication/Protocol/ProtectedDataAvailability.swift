import Foundation
import Security

public protocol ProtectedDataAvailability: Sendable {
    var isAvailable: Bool { get }
}

public struct ProtectedDataUnavailable: Error, Equatable, Sendable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }
}

public struct KeychainProtectedDataProbe: ProtectedDataAvailability {
    private let service: String
    private let account: String

    public init(service: String = "Authentication.ProtectedDataProbe") {
        self.service = service
        self.account = "probe"
    }

    public var isAvailable: Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data([0])
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess {
            SecItemDelete(query as CFDictionary)
        }
        return status != errSecInteractionNotAllowed
    }
}
