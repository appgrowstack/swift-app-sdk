import Foundation

public struct AuthUser: Identifiable, Sendable, Equatable {
    public let id: String

    public let email: String?
    public let displayName: String?
    public let isAnonymous: Bool

    public let providerIDs: [AuthProviderID]

    public init(
        id: String,
        email: String? = nil,
        displayName: String? = nil,
        isAnonymous: Bool = false,
        providerIDs: [AuthProviderID] = []
    ) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.isAnonymous = isAnonymous
        self.providerIDs = providerIDs
    }
}
