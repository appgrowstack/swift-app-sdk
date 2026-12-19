import Foundation

public struct CampaignPresentation: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let campaign: String
    public let setVersion: Int
    public let trigger: String
    public let placement: String
    public let values: [String: CampaignResolvedValue]
    let event: CampaignObservedEvent
    let onTap: CampaignTap

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    public func values<Values: Decodable>(as type: Values.Type) throws -> Values {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Values.self, from: JSONEncoder().encode(values))
    }
}

public struct CampaignOffer<Placement: CampaignPlacement>: Identifiable {
    public let presentation: CampaignPresentation
    public let values: Placement.Values
    public let tap: @MainActor () -> Void
    public let answer: @MainActor (String) -> Void
    public let dismiss: @MainActor (CampaignDismissal) -> Void

    public var id: UUID { presentation.id }
}

public enum CampaignResetPart: String, Sendable, Hashable, CaseIterable {
    case counts, sides, set
}

public struct CampaignLoadedSet: Sendable, Hashable {
    public let version: Int
    public let result: String
    public let fetchedAt: Date?
    public let etag: String?
}
