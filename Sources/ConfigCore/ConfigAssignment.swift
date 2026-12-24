import ExperimentCore
import Foundation
import Security
import StoreKit

public struct ConfigAssignment: Sendable, Hashable {
    public let id: String
    public let source: AssignmentSource

    public init(id: String, source: AssignmentSource) {
        self.id = id
        self.source = source
    }

    public static func install(_ installID: String) -> ConfigAssignment {
        ConfigAssignment(id: installID, source: .installID)
    }

    public static func stored(installID: String, store: any ConfigAssignmentStore = KeychainConfigAssignmentStore()) -> ConfigAssignment {
        kept(in: store) ?? .install(installID)
    }

    private static func kept(in store: any ConfigAssignmentStore) -> ConfigAssignment? {
        if let id = store.appTransactionID { return ConfigAssignment(id: id, source: .appTransaction) }
        return store.pinnedInstallID.map { .install($0) }
    }

    public static func resolve(installID: String, store: any ConfigAssignmentStore = KeychainConfigAssignmentStore(),
                               timeout: Duration = .seconds(2),
                               appTransactionID: @escaping @Sendable () async -> String? = ConfigAssignment.appStoreTransactionID)
        async -> ConfigAssignment {
        if let kept = kept(in: store) { return kept }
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
        if let kept = kept(in: store) { return kept }
        guard let id = read, !id.isEmpty else {
            store.pinnedInstallID = installID
            return .install(installID)
        }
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
    var pinnedInstallID: String? { get nonmutating set }
}

public struct KeychainConfigAssignmentStore: ConfigAssignmentStore {
    public static let service = "app_config.assignment"
    public static let account = "app_transaction_id"
    public static let pinnedInstallAccount = "pinned_install_id"

    public init() {}

    public var appTransactionID: String? {
        get { read(Self.account) }
        nonmutating set { write(newValue, Self.account) }
    }

    public var pinnedInstallID: String? {
        get { read(Self.pinnedInstallAccount) }
        nonmutating set { write(newValue, Self.pinnedInstallAccount) }
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    private func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let id = String(data: data, encoding: .utf8), !id.isEmpty else { return nil }
        return id
    }

    private func write(_ value: String?, _ account: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard let value else { return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
