public struct DebugItem: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case board
        case export
        case internalDevice
        case entitlementOverride
        case purchaseSimulation
        case sandboxRefund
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
    public let section: DebugSection
    public let kind: Kind

    public init(id: String, group: DebugItemGroup, section: DebugSection, kind: Kind) {
        self.id = id
        self.group = group
        self.section = section
        self.kind = kind
    }
}

public enum DebugSection: String, Sendable, Hashable, Codable, CaseIterable {
    case main, show, erase, device, inspect, development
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
    public static let purchaseRefund = "debug.purchase.refund"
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
    public static let erasedInMenu = [DebugResets.campaignCounts, DebugResets.firstLaunch, DebugResets.campaignSides, DebugResets.offers,
                                      DebugResets.entitlementCache, DebugResets.campaignSet]

    public static func all(resets: [String], scenarios: [String], sessions: Bool, refunds: Bool) -> [DebugItem] {
        var items: [DebugItem] = [DebugItem(id: DebugItemID.entitlementOverride, group: .override, section: .main, kind: .entitlementOverride)]
        if resets.contains(DebugReset.onboarding) {
            items.append(DebugItem(id: DebugItemID.reset(DebugReset.onboarding), group: .override, section: .main, kind: .reset(DebugReset.onboarding)))
        }
        items += [
            DebugItem(id: DebugItemID.clockOffset, group: .override, section: .main, kind: .clock),
            DebugItem(id: DebugItemID.purchaseSimulate, group: .override, section: .main, kind: .purchaseSimulation),
        ]
        if refunds { items.append(DebugItem(id: DebugItemID.purchaseRefund, group: .override, section: .main, kind: .sandboxRefund)) }
        items += [
            DebugItem(id: DebugItemID.experimentPin, group: .override, section: .main, kind: .experimentPin),
            DebugItem(id: DebugItemID.reset(DebugResets.overrides), group: .override, section: .main, kind: .reset(DebugResets.overrides)),
            DebugItem(id: DebugItemID.presentPlacement, group: .override, section: .show, kind: .presentPlacement),
            DebugItem(id: DebugItemID.presentScreen, group: .override, section: .show, kind: .presentScreen),
            DebugItem(id: DebugItemID.presentCampaign, group: .override, section: .show, kind: .presentCampaign),
            DebugItem(id: DebugItemID.presentLink, group: .override, section: .show, kind: .presentLink),
        ]
        items += resets.filter { $0 != DebugReset.onboarding }.map { DebugItem(id: DebugItemID.reset($0), group: .override, section: .erase, kind: .reset($0)) }
        items.append(DebugItem(id: DebugItemID.offersClear, group: .override, section: .erase, kind: .offersClear))
        items += erasedInMenu.map { DebugItem(id: DebugItemID.reset($0), group: .override, section: .erase, kind: .reset($0)) }
        items += [
            DebugItem(id: DebugItemID.resetEverything, group: .override, section: .erase, kind: .resetEverything),
            DebugItem(id: DebugItemID.internalDevice, group: .read, section: .device, kind: .internalDevice),
            DebugItem(id: DebugItemID.export, group: .read, section: .device, kind: .export),
        ]
        let boards = [DebugItemID.boardEntitlement, DebugItemID.boardTraces, DebugItemID.boardExplain, DebugItemID.boardEvents, DebugItemID.boardCampaigns,
                      DebugItemID.boardOffers, DebugItemID.boardSet, DebugItemID.boardSessions, DebugItemID.boardState]
        items += boards.filter { sessions || $0 != DebugItemID.boardSessions }
            .map { DebugItem(id: $0, group: .read, section: .inspect, kind: .board) }
        items.append(DebugItem(id: DebugItemID.source, group: .development, section: .development, kind: .source))
        items += scenarios.map { DebugItem(id: DebugItemID.scenario($0), group: .development, section: .development, kind: .scenario($0)) }
        return items
    }

    public static func visible(_ items: [DebugItem], for visibility: DebugVisibility) -> [DebugItem] {
        items.filter { visibility.shows($0.group) }
    }
}
