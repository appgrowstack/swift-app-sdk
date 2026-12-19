import Foundation

public struct CampaignPreview: Sendable, Equatable, Hashable {
    public struct Entry: Sendable, Equatable, Hashable {
        public let campaign: String
        public let screen: String?

        public init(campaign: String, screen: String? = nil) {
            self.campaign = campaign
            self.screen = screen
        }
    }

    public let entries: [Entry]

    public init(_ entries: [Entry] = []) {
        self.entries = entries
    }

    public static let none = CampaignPreview()

    public var isEmpty: Bool { entries.isEmpty }

    public static func parse(_ raw: String?) -> CampaignPreview {
        guard let raw else { return .none }
        let entries = raw.split(separator: ",").compactMap { item -> Entry? in
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let campaign = parts.first, Self.isID(campaign) else { return nil }
            guard parts.count == 2 else { return Entry(campaign: campaign) }
            return Self.isID(parts[1]) ? Entry(campaign: campaign, screen: parts[1]) : nil
        }
        return CampaignPreview(entries)
    }

    static func isID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 128 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    func choice(in set: CampaignSet, placement: String, params: CampaignParams) -> CampaignScreenChoice? {
        for entry in entries {
            guard let campaign = set.campaigns.first(where: { $0.id == entry.campaign }),
                  campaign.type == .screen, campaign.placements.contains(placement) else { continue }
            if let id = entry.screen {
                guard let screen = set.screens[id] else { continue }
                return CampaignScreenChoice(campaign: campaign.id, screen: screen, setVersion: set.version, placement: placement,
                                            paywall: campaign.paywall, flow: campaign.flow)
            }
            switch campaign.screen {
            case .id(let id)?:
                guard let screen = set.screens[id] else { continue }
                return CampaignScreenChoice(campaign: campaign.id, screen: screen, setVersion: set.version, placement: placement,
                                            paywall: campaign.paywall, flow: campaign.flow)
            case .param(let key)?:
                guard let id = params.read(key, .string), let screen = set.screens[id] else { continue }
                return CampaignScreenChoice(campaign: campaign.id, screen: screen, setVersion: set.version, placement: placement, params: [key],
                                            paywall: campaign.paywall, flow: campaign.flow)
            case nil:
                continue
            }
        }
        return nil
    }
}
