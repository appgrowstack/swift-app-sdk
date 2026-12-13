import Foundation

public enum CampaignPlacementResult: String, Sendable, Hashable {
    case purchased
    case closed
    case skipped
}

@MainActor
public protocol CampaignScreenPresenting: AnyObject {
    var clock: any RemoteScreenClock { get }
    var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)? { get set }
    var visibleResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)? { get set }
    var onShown: (@MainActor (RemoteScreenRequest) -> Void)? { get set }
    func hold(_ request: RemoteScreenRequest) async
    func present(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                 presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> RemoteScreenResult
    func dropStale(keeping sha256s: Set<String>)
    func prefetch(_ screens: [RemoteScreenSpec]) async
    var lastCloseHow: RemoteScreenCloseHow? { get }
    var lastPaywallClose: CampaignPaywallClose? { get }
}

public extension CampaignScreenPresenting {
    var lastCloseHow: RemoteScreenCloseHow? { nil }
    var lastPaywallClose: CampaignPaywallClose? { nil }
}
