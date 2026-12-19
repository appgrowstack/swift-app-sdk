public struct DebugItem: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case board
        case export
        case internalDevice
        case entitlementOverride
        case purchaseSimulation
        case presentPlacement
        case presentCampaign
        case presentScreen
        case presentLink
        case reset(String)
        case resetEverything
        case clock
        case experimentPin
        case offersClear
        case source
        case scenario(String)
    }

    public let id: String
    public let group: DebugItemGroup
    public let kind: Kind

    public init(id: String, group: DebugItemGroup, kind: Kind) {
        self.id = id
        self.group = group
        self.kind = kind
    }
}

public enum DebugItemID {
    public static let boardState = "debug.board.state"
    public static let boardEntitlement = "debug.board.entitlement"
    public static let boardSet = "debug.board.set"
    public static let boardCampaigns = "debug.board.campaigns"
    public static let boardTraces = "debug.board.traces"
    public static let boardExplain = "debug.board.explain"
    public static let boardEvents = "debug.board.events"
    public static let boardSessions = "debug.board.sessions"
    public static let boardOffers = "debug.board.offers"
    public static let export = "debug.export"
    public static let internalDevice = "debug.internal_device"
    public static let entitlementOverride = "debug.entitlement.override"
    public static let purchaseSimulate = "debug.purchase.simulate"
    public static let presentPlacement = "debug.present.placement"
    public static let presentCampaign = "debug.present.campaign"
    public static let presentScreen = "debug.present.screen"
    public static let presentLink = "debug.present.link"
    public static let resetEverything = "debug.reset.everything"
    public static let clockOffset = "debug.clock.offset"
    public static let experimentPin = "debug.experiment.pin"
    public static let offersClear = "debug.offers.clear"
    public static let source = "debug.source"

    public static func reset(_ id: String) -> String { "debug.reset.\(id)" }
    public static func scenario(_ id: String) -> String { "debug.scenario.\(id)" }
}

public enum DebugItems {
    public static func all(resets: [String], scenarios: [String], sessions: Bool) -> [DebugItem] {
        var items: [DebugItem] = [
            DebugItem(id: DebugItemID.boardState, group: .read, kind: .board),
            DebugItem(id: DebugItemID.boardEntitlement, group: .read, kind: .board),
            DebugItem(id: DebugItemID.boardSet, group: .read, kind: .board),
            DebugItem(id: DebugItemID.boardCampaigns, group: .read, kind: .board),
            DebugItem(id: DebugItemID.boardTraces, group: .read, kind: .board),
            DebugItem(id: DebugItemID.boardExplain, group: .read, kind: .board),
            DebugItem(id: DebugItemID.boardEvents, group: .read, kind: .board),
        ]
        if sessions { items.append(DebugItem(id: DebugItemID.boardSessions, group: .read, kind: .board)) }
        items += [
            DebugItem(id: DebugItemID.boardOffers, group: .read, kind: .board),
            DebugItem(id: DebugItemID.export, group: .read, kind: .export),
            DebugItem(id: DebugItemID.internalDevice, group: .read, kind: .internalDevice),
            DebugItem(id: DebugItemID.entitlementOverride, group: .override, kind: .entitlementOverride),
            DebugItem(id: DebugItemID.purchaseSimulate, group: .override, kind: .purchaseSimulation),
            DebugItem(id: DebugItemID.presentPlacement, group: .override, kind: .presentPlacement),
            DebugItem(id: DebugItemID.presentCampaign, group: .override, kind: .presentCampaign),
            DebugItem(id: DebugItemID.presentScreen, group: .override, kind: .presentScreen),
            DebugItem(id: DebugItemID.presentLink, group: .override, kind: .presentLink),
        ]
        items += DebugResets.order(app: resets).map { DebugItem(id: DebugItemID.reset($0), group: .override, kind: .reset($0)) }
        items += [
            DebugItem(id: DebugItemID.resetEverything, group: .override, kind: .resetEverything),
            DebugItem(id: DebugItemID.clockOffset, group: .override, kind: .clock),
            DebugItem(id: DebugItemID.experimentPin, group: .override, kind: .experimentPin),
            DebugItem(id: DebugItemID.offersClear, group: .override, kind: .offersClear),
            DebugItem(id: DebugItemID.source, group: .development, kind: .source),
        ]
        items += scenarios.map { DebugItem(id: DebugItemID.scenario($0), group: .development, kind: .scenario($0)) }
        return items
    }

    public static func visible(_ items: [DebugItem], for visibility: DebugVisibility) -> [DebugItem] {
        items.filter { visibility.shows($0.group) }
    }
}
