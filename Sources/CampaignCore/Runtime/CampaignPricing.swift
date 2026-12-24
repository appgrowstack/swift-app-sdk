import Foundation

public struct CampaignPricing: Sendable {
    public var personTier: @MainActor @Sendable () -> String?
    public var assignmentSource: @Sendable () async -> String?
    public var storefront: @Sendable () async -> String?
    public var refresh: @MainActor @Sendable (_ storefront: String?) async -> Void
    public var exposed: @MainActor @Sendable (_ tier: String) -> Void

    public init(personTier: @escaping @MainActor @Sendable () -> String? = { nil }, assignmentSource: @escaping @Sendable () async -> String? = { nil },
                storefront: @escaping @Sendable () async -> String? = { nil },
                refresh: @escaping @MainActor @Sendable (_ storefront: String?) async -> Void = { _ in },
                exposed: @escaping @MainActor @Sendable (_ tier: String) -> Void = { _ in }) {
        self.personTier = personTier
        self.assignmentSource = assignmentSource
        self.storefront = storefront
        self.refresh = refresh
        self.exposed = exposed
    }

    public static let none = CampaignPricing()
}
