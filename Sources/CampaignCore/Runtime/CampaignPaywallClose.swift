import Foundation

public enum CampaignPaywallOutcome: Sendable, Hashable {
    case purchased
    case pending
    case declined
    case abandoned(plan: String)
    case failed(plan: String)
}

public enum CampaignPaywallVia: String, Sendable, Hashable {
    case closeButton = "close_button"
    case later
    case continueFree = "continue_free"
    case auto
    case swipeDown = "swipe_down"
}

public struct CampaignPaywallClose: Sendable, Hashable {
    public let placement: String
    public let campaign: String?
    public let screen: String?
    public let outcome: CampaignPaywallOutcome
    public let seconds: Double
    public let planSelected: Bool
    public let via: CampaignPaywallVia?

    public init(placement: String, campaign: String? = nil, screen: String? = nil, outcome: CampaignPaywallOutcome, seconds: Double,
                planSelected: Bool = false, via: CampaignPaywallVia? = nil) {
        self.placement = placement
        self.campaign = campaign
        self.screen = screen
        self.outcome = outcome
        self.seconds = max(0, seconds)
        self.planSelected = planSelected
        self.via = via
    }

    public var signal: CampaignDeclineSignal? {
        var origin: [String: CampaignValue] = ["placement": .string(placement)]
        if let campaign { origin["campaign"] = .string(campaign) }
        if let screen { origin["screen"] = .string(screen) }
        switch outcome {
        case .purchased, .pending:
            return nil
        case .declined:
            origin["plan_selected"] = .bool(planSelected)
            origin["seconds"] = .double((seconds * 10).rounded() / 10)
            if let via { origin["via"] = .string(via.rawValue) }
            return CampaignDeclineSignal(kind: .declined, props: origin)
        case .abandoned(let plan):
            origin["product"] = .string(plan)
            return CampaignDeclineSignal(kind: .abandoned, props: origin)
        case .failed(let plan):
            origin["product"] = .string(plan)
            return CampaignDeclineSignal(kind: .failed, props: origin)
        }
    }
}

public struct CampaignDeclineSignal: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case declined, abandoned, failed

        public var event: String {
            switch self {
            case .declined: "paywall_declined"
            case .abandoned: "paywall_purchase_abandoned"
            case .failed: "paywall_purchase_failed"
            }
        }

        public var placement: String {
            switch self {
            case .declined: "after_decline"
            case .abandoned: "after_abandon"
            case .failed: "after_fail"
            }
        }
    }

    public static let followUpPlacements: Set<String> = Set(Kind.allCases.map(\.placement)).union(["after_survey"])

    public let kind: Kind
    public let props: [String: CampaignValue]

    public var event: CampaignEvent { CampaignEvent(name: kind.event, parameters: props) }

    public var placement: String { kind.placement }
}
