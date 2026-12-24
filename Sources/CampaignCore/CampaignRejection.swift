import RulesCore

struct CampaignRejection: Error, Equatable {
    let reason: CampaignRejectReason

    init(_ reason: CampaignRejectReason) { self.reason = reason }

    init(rule rejection: RuleRejection) {
        switch rejection {
        case .invalid: self.init(.invalid)
        case .unknownOperator: self.init(.unknownOperator)
        case .unknownFact: self.init(.unknownFact)
        }
    }

    static let invalid = CampaignRejection(.invalid)
}
