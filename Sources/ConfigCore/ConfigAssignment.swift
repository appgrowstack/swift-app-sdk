import Foundation
import Security
import StoreKit

public struct ConfigAssignment: Sendable, Hashable {
    public enum Source: String, Sendable, Hashable, CaseIterable {
        case appTransaction = "app_transaction"
        case androidID = "android_id"
        case installID = "install_id"
    }

    public let id: String
    public let source: Source

    public init(id: String, source: Source) {
        self.id = id
        self.source = source
    }

    public static func install(_ installID: String) -> ConfigAssignment {
        ConfigAssignment(id: installID, source: .installID)
    }

    public static func stored(installID: String, store: any ConfigAssignmentStore = KeychainConfigAssignmentStore()) -> ConfigAssignment {
        store.appTransactionID.map { ConfigAssignment(id: $0, source: .appTransaction) } ?? .install(installID)
    }

    public static func resolve(installID: String, store: any ConfigAssignmentStore = KeychainConfigAssignmentStore(),
                               timeout: Duration = .seconds(2),
                               appTransactionID: @escaping @Sendable () async -> String? = ConfigAssignment.appStoreTransactionID)
        async -> ConfigAssignment {
        if let kept = store.appTransactionID { return ConfigAssignment(id: kept, source: .appTransaction) }
        let read = await withTaskGroup(of: String?.self) { group -> String? in
            group.addTask { await appTransactionID() }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let id = read, !id.isEmpty else { return .install(installID) }
        store.appTransactionID = id
        return ConfigAssignment(id: id, source: .appTransaction)
    }

    public static let appStoreTransactionID: @Sendable () async -> String? = {
        guard #available(iOS 18.4, macOS 15.4, *) else { return nil }
        guard let result = try? await AppTransaction.shared, case .verified(let transaction) = result else { return nil }
        return transaction.appTransactionID
    }
}

public protocol ConfigAssignmentStore: Sendable {
    var appTransactionID: String? { get nonmutating set }
}

public struct KeychainConfigAssignmentStore: ConfigAssignmentStore {
    public static let service = "app_config.assignment"
    public static let account = "app_transaction_id"

    public init() {}

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    public var appTransactionID: String? {
        get {
            var q = query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
                  let id = String(data: data, encoding: .utf8), !id.isEmpty else { return nil }
            return id
        }
        nonmutating set {
            SecItemDelete(query as CFDictionary)
            guard let newValue else { return }
            var q = query
            q[kSecValueData as String] = Data(newValue.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
