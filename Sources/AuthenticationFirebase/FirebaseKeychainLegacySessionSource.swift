import Foundation
import Authentication

public struct FirebaseKeychainLegacySessionSource: LegacySessionSource {
    public static let defaultAppName = "__FIRAPP_DEFAULT"

    private let item: FirebaseUserKeychainItem
    private let keychain: any KeychainItems
    private let protectedData: any ProtectedDataAvailability

    public init(
        googleAppID: String,
        appName: String = Self.defaultAppName,
        protectedData: any ProtectedDataAvailability = KeychainProtectedDataProbe()
    ) {
        self.init(
            item: FirebaseUserKeychainItem(googleAppID: googleAppID, appName: appName),
            keychain: SystemKeychain(),
            protectedData: protectedData
        )
    }

    init(item: FirebaseUserKeychainItem, keychain: any KeychainItems, protectedData: any ProtectedDataAvailability) {
        self.item = item
        self.keychain = keychain
        self.protectedData = protectedData
    }

    public func storedUser() throws -> FirebaseKeychainUser? {
        guard let data = try item.read(from: keychain) else {
            guard protectedData.isAvailable else { throw ProtectedDataUnavailable(status: errSecItemNotFound) }
            return nil
        }
        return try FirebaseUserArchive.decode(data, key: item.userKey)
    }

    public func legacyCredential() async throws -> LegacyCredential? {
        try storedUser().map { .firebaseRefreshToken($0.refreshToken) }
    }

    public func discard() async throws {
        try item.remove(from: keychain)
    }
}

public struct FirebaseKeychainUser: Sendable, Equatable {
    public let uid: String
    public let refreshToken: String
    public let isAnonymous: Bool
    public let email: String?
    public let displayName: String?
    public let firebaseProviderIDs: [String]

    public init(
        uid: String,
        refreshToken: String,
        isAnonymous: Bool,
        email: String?,
        displayName: String?,
        firebaseProviderIDs: [String]
    ) {
        self.uid = uid
        self.refreshToken = refreshToken
        self.isAnonymous = isAnonymous
        self.email = email
        self.displayName = displayName
        self.firebaseProviderIDs = firebaseProviderIDs
    }

    public var authUser: AuthUser {
        AuthUser(
            id: uid,
            email: email,
            displayName: displayName,
            isAnonymous: isAnonymous,
            providerIDs: firebaseProviderIDs.compactMap { id in
                switch id {
                case "apple.com": .apple
                case "google.com": .google
                default: nil
                }
            }
        )
    }
}

extension FirebaseKeychainUser: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "FirebaseKeychainUser(uid: \(uid), isAnonymous: \(isAnonymous), "
            + "providers: \(firebaseProviderIDs), refreshToken: <redacted>)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["uid": uid, "isAnonymous": isAnonymous, "firebaseProviderIDs": firebaseProviderIDs, "secrets": "<redacted>"],
            displayStyle: .struct
        )
    }
}

public enum FirebaseKeychainError: Error, Equatable, Sendable {
    case keychainFailed(status: OSStatus)
    case notAKeyedArchive(reason: String)
    case unexpectedArchive(reason: String)
}
