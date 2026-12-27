import AppEnvironment
import Foundation

public struct DebugRow: Sendable, Hashable, Identifiable {
    public let label: String
    public let value: String

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    public var id: String { label + "\u{0}" + value }
}

public struct DebugCampaign: Sendable, Hashable, Identifiable {
    public let id: String
    public let type: String
    public let status: String
    public let placement: String
    public let steps: [String]

    public init(id: String, type: String, status: String, placement: String, steps: [String] = []) {
        self.id = id
        self.type = type
        self.status = status
        self.placement = placement
        self.steps = steps
    }
}

public struct DebugExperiment: Sendable, Hashable, Identifiable {
    public let id: String
    public let variants: [String]

    public init(id: String, variants: [String]) {
        self.id = id
        self.variants = variants
    }
}

public enum DebugPurchaseChoice: String, Sendable, Hashable, CaseIterable {
    case success, cancelled, pending, failed
}

public enum DebugRestoreChoice: String, Sendable, Hashable, CaseIterable {
    case found, nothing, failed
}

public enum DebugRefundResult: String, Sendable, Hashable, CaseIterable {
    case requested, cancelled, alreadyRequested, failed, nothing
}

public enum DebugQuestion: Sendable, Hashable, Identifiable {
    case purchase(productID: String)
    case restore

    public var id: String {
        switch self {
        case .purchase(let productID): "purchase:" + productID
        case .restore: "restore"
        }
    }
}

public protocol DebugPaywallPresenting: Sendable {
    func debugPlacements() async -> [String]
    func debugScreens() async -> [String]
    func presentIgnoringConditions(placement: String) async
    func present(screen: String, placement: String) async
    func explain(placement: String) async -> [DebugRow]
}

public protocol DebugOfferClearing: Sendable {
    func debugOfferWindows() async -> [DebugOfferWindow]
    func clearOfferWindows(includingServer: Bool) async
}

@MainActor
public protocol DebugConnection: AnyObject {
    var reason: AppEnvironment.Reason { get }
    var marks: Set<String> { get }
    var hasSessions: Bool { get }
    var asksForRefunds: Bool { get }
    var isInternalDevice: Bool { get }

    func refresh() async
    func board(_ id: String) async -> [DebugRow]
    func export(overrides: DebugOverrides, readsOverrides: Bool) async -> DebugExport
    func products() -> [String]
    func sandboxPurchaseToRefund() async -> UInt64?
    func experiments() -> [DebugExperiment]
    func campaigns() -> [DebugCampaign]
    func present(campaign: String) async
    func placements() async -> [String]
    func screens() async -> [String]
    func present(placement: String) async
    func present(screen: String, placement: String) async
    func explain(placement: String) async -> [DebugRow]
    func clearOffers(includingServer: Bool) async
    func resetSDK(_ id: String) async
    func renewInstall()
    func apply(_ overrides: DebugOverrides, readsOverrides: Bool, changed: DebugOverrideKind?)
    func setInternalDevice(_ on: Bool)
    func preview(_ url: URL) -> Bool
    func preview(payload: String) -> Bool
    func claimOwner(_ url: URL) async -> Bool
    func record(_ event: DebugEvent)
}
