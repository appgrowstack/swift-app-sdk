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
    var onInlineClosed: (@MainActor (RemoteScreenRequest, RemoteScreenCloseHow) -> Void)? { get set }
    var onPersonChange: (@MainActor () -> Void)? { get set }
    var personTurn: Int { get }
    var inlineAgain: (@MainActor (RemoteScreenRequest, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)? { get set }
    var leftWithThePerson: Bool { get }
    func hold(_ request: RemoteScreenRequest) async
    func prepareSurface(_ request: RemoteScreenRequest) async -> Bool
    func present(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                 presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> RemoteScreenResult
    func dropStale(keeping sha256s: Set<String>)
    func prefetch(_ screens: [RemoteScreenSpec]) async
    var lastCloseHow: RemoteScreenCloseHow? { get }
    var lastPaywallClose: CampaignPaywallClose? { get }
}

public extension CampaignScreenPresenting {
    var onInlineClosed: (@MainActor (RemoteScreenRequest, RemoteScreenCloseHow) -> Void)? {
        get { nil }
        set {}
    }
    var onPersonChange: (@MainActor () -> Void)? {
        get { nil }
        set {}
    }
    var personTurn: Int { 0 }
    var inlineAgain: (@MainActor (RemoteScreenRequest, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)? {
        get { nil }
        set {}
    }
    var leftWithThePerson: Bool { false }
    func prepareSurface(_ request: RemoteScreenRequest) async -> Bool { false }
    var lastCloseHow: RemoteScreenCloseHow? { nil }
    var lastPaywallClose: CampaignPaywallClose? { nil }
}
