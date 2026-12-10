import Foundation

public struct RemoteScreenPriceTier: Sendable, Hashable {
    public let id: String
    public let offering: String
    public let isDefault: Bool

    public init(id: String, offering: String, isDefault: Bool = false) {
        self.id = id
        self.offering = offering
        self.isDefault = isDefault
    }
}

public enum RemoteScreenPricing {
    public static let defaultOnlyStorefronts: Set<String> = [
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT", "NL",
        "PL", "PT", "RO", "SK", "SI", "ES", "SE", "GB",
        "AUT", "BEL", "BGR", "HRV", "CYP", "CZE", "DNK", "EST", "FIN", "FRA", "DEU", "GRC", "HUN", "IRL", "ITA", "LVA", "LTU",
        "LUX", "MLT", "NLD", "POL", "PRT", "ROU", "SVK", "SVN", "ESP", "SWE", "GBR",
    ]

    public static func tier(_ ladder: [RemoteScreenPriceTier], personTier: String?, assignmentSource: String?,
                            storefront: String?) -> RemoteScreenPriceTier? {
        let fallback = ladder.first(where: \.isDefault) ?? ladder.first
        guard let personTier, assignmentSource != "install_id",
              !(storefront.map { defaultOnlyStorefronts.contains($0.uppercased()) } ?? false) else { return fallback }
        return ladder.first { $0.id == personTier } ?? fallback
    }
}
