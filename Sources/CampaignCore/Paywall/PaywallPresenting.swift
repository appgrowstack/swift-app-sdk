import Foundation
import Observation
import PurchasesCore
import RulesCore

public struct PaywallStepHandle: Sendable, Hashable {
    public let id: Int
    package let removal: ScreenRemoval?

    public init(_ id: Int) {
        self.init(id, removal: nil)
    }

    package init(_ id: Int, removal: ScreenRemoval?) {
        self.id = id
        self.removal = removal
    }

    public static func == (left: PaywallStepHandle, right: PaywallStepHandle) -> Bool { left.id == right.id }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

public enum PaywallStepEnd: Sendable, Hashable {
    case closed(RemoteScreenCloseHow)
    case purchased
    case restored
    case failed
    case next(String)
    case openOffer
    case expired
    case entitled
    case personChanged

    public init(_ end: RemoteScreenStepEnd) {
        self = switch end {
        case .closed(let how): .closed(how)
        case .purchased: .purchased
        case .restored: .restored
        case .failed: .failed
        case .next(let name): .next(name)
        case .openOffer: .openOffer
        }
    }
}

@MainActor
public protocol PaywallPresenting: AnyObject {
    var onPurchased: (@MainActor (StoreTransaction) -> Void)? { get set }
    func seed(_ bundles: [String: Data]) async
    func openStep(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                  presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle?
    func replaceStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest,
                     presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle?
    func reopenStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest) async -> Bool
    func waitStep(_ handle: PaywallStepHandle) async -> PaywallStepEnd
    func closeStep(_ handle: PaywallStepHandle) async
    func leaveStep(_ handle: PaywallStepHandle) async
    func leftWithThePerson(_ handle: PaywallStepHandle) -> Bool
    func interruptSteps(_ end: PaywallStepEnd)
    func endStep(_ handle: PaywallStepHandle) -> CampaignPaywallClose?
    func openMinimal(_ model: MinimalPaywallModel) async -> PaywallStepHandle?
}

@MainActor
@Observable
public final class MinimalPaywallModel {
    public enum Phase: Sendable, Hashable {
        case loading, ready, empty, purchasing, restoring
    }

    public enum Notice: Sendable, Hashable {
        case purchaseFailed, nothingToRestore, restoreFailed, pending
    }

    public let appName: String
    public let legal: CampaignLegal?
    public var closable = false
    public private(set) var packages: [PurchasePackage] = []
    public private(set) var phase: Phase = .loading
    public private(set) var notice: Notice?
    @ObservationIgnored public var onEnd: (@MainActor (PaywallStepEnd) -> Void)?
    @ObservationIgnored public var onPurchased: (@MainActor (StoreTransaction) -> Void)?
    @ObservationIgnored private let purchases: ScreenPurchases
    @ObservationIgnored private let offering: OfferingID
    @ObservationIgnored private var wasRemovedDuringStoreCall = false

    public init(appName: String, legal: CampaignLegal?, purchasing: any StorePurchasing, entitlements: EntitlementResolver? = nil,
                offering: OfferingID = "default") {
        self.appName = appName
        self.legal = legal
        self.purchases = ScreenPurchases(purchasing: purchasing, entitlements: entitlements)
        self.offering = offering
    }

    public func load() async {
        phase = .loading
        packages = await purchases.packages(offering)
        phase = packages.isEmpty ? .empty : .ready
    }

    public func purchase(_ package: PurchasePackage) async {
        guard phase == .ready else { return }
        phase = .purchasing
        notice = nil
        let outcome = await purchases.purchase(package, option: nil)
        phase = .ready
        switch outcome {
        case .purchased(let transaction):
            onPurchased?(transaction)
            onEnd?(.purchased)
            return
        case .pending: notice = .pending
        case .failed: notice = .purchaseFailed
        case .cancelled: break
        }
        if wasRemovedDuringStoreCall { screenWasRemoved() }
    }

    public func restore() async {
        guard phase == .ready || phase == .empty else { return }
        let before = phase
        phase = .restoring
        notice = nil
        let outcome = await purchases.restore()
        phase = before
        switch outcome {
        case .restored(let transactions) where !transactions.isEmpty:
            onEnd?(.restored)
            return
        case .restored, .nothingToRestore: notice = .nothingToRestore
        case .failed: notice = .restoreFailed
        }
        if wasRemovedDuringStoreCall { screenWasRemoved() }
    }

    public func entitled() {
        onEnd?(.entitled)
    }

    package func screenWasRemoved() {
        wasRemovedDuringStoreCall = phase == .purchasing || phase == .restoring
        guard !wasRemovedDuringStoreCall else { return }
        onEnd?(.closed(.action))
    }

    public func close() {
        guard closable, phase != .purchasing else { return }
        onEnd?(.closed(.closeButton))
    }
}

public struct PaywallBundledFile: Sendable {
    public let set: CampaignSet
    public let bundles: [String: Data]

    public static func load(_ data: Data, registry: CampaignRegistry, keys: [SigningKey]) -> PaywallBundledFile? {
        guard let file = try? BundledCampaignsFile(data, keys: keys),
              case .loaded(let set, _) = CampaignSetLoader.load(file.set, registry: registry) else { return nil }
        return PaywallBundledFile(set: set, bundles: file.bundles)
    }

    public func choice(_ placement: String, params: CampaignParams) -> CampaignScreenChoice? {
        let candidates = set.campaigns
            .filter { $0.type == .screen && $0.status == "active" && $0.placements.contains(placement) && $0.audience == nil }
            .sorted(by: CampaignRules.ranksBefore)
        for campaign in candidates {
            guard let ref = campaign.screen, let (screen, keys) = CampaignRules.screen(ref, set: set, params: params) else { continue }
            return CampaignScreenChoice(campaign: campaign.id, screen: screen, setVersion: set.version, placement: placement, params: keys,
                                        paywall: campaign.paywall, flow: campaign.flow)
        }
        return nil
    }
}
