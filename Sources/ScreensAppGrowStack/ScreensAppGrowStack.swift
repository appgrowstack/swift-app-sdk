import AppGrowStackCore
import CampaignCore
import ConfigCore
import Foundation
import ScreensCore
#if canImport(StoreKit)
import StoreKit
#endif
#if canImport(WebKit)
import ScreensWebKit
#endif

public struct AppGrowStackScreenBundleFetcher: RemoteScreenBundleFetching {
    let stack: AppGrowStack

    public init(stack: AppGrowStack) {
        self.stack = stack
    }

    func request(sha256: String) -> URLRequest {
        var request = stack.request("GET", "/v1/screens/bundles/\(stack.publicKey)/\(sha256)", sdk: ScreensSDK.name,
                                    version: ScreensSDK.version)
        request.timeoutInterval = 20
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        return request
    }

    public func fetch(sha256: String) async throws -> Data {
        let (data, response) = try await stack.send(request(sha256: sha256))
        guard response.statusCode == 200 else { throw AppGrowStackScreenBundleFailure(status: response.statusCode) }
        return data
    }
}

public struct AppGrowStackScreenBundleFailure: Error, Sendable, Hashable {
    public let status: Int
}

public enum AppGrowStackScreenMapping {
    public static func spec(_ screen: CampaignScreen) -> RemoteScreenSpec? {
        guard let kind = RemoteScreenKind(rawValue: screen.kind), let fallback = RemoteScreenFallback(screen.fallback) else { return nil }
        return RemoteScreenSpec(id: screen.id, sha256: screen.sha256, kind: kind, minHost: screen.minHost.map { ["ios": $0] } ?? [:],
                                fallback: fallback, facts: screen.facts, swipeToClose: screen.swipe,
                                presentation: RemoteScreenPresentation(rawValue: screen.presentation) ?? .full, bytes: screen.bytes,
                                scriptSHA256: screen.scriptSHA256, close: screen.close.flatMap(RemoteScreenClose.init(rawValue:)))
    }

    public static func specs(_ set: CampaignSet) -> [String: RemoteScreenSpec] {
        set.screens.compactMapValues(spec)
    }

    public static func ladder(_ tiers: [CampaignPriceTier]) -> [RemoteScreenPriceTier] {
        tiers.map { RemoteScreenPriceTier(id: $0.id, offering: $0.offering, isDefault: $0.isDefault) }
    }

    public static func fact(_ fact: AppGrowStackFact) -> RemoteScreenFact {
        switch fact {
        case .string(let value): .string(value)
        case .int(let value): .int(value)
        case .double(let value): .double(value)
        case .bool(let value): .bool(value)
        case .date(let value): .date(value)
        }
    }

    public static func campaignValue(_ fact: RemoteScreenFact) -> CampaignValue {
        switch fact {
        case .string(let value): .string(value)
        case .int(let value): .int(value)
        case .double(let value): .double(value)
        case .bool(let value): .bool(value)
        case .date(let value): .int(Int((value.timeIntervalSince1970 * 1000).rounded()))
        }
    }

    public static func presented(_ presented: RemoteScreenPresented, tap: AppGrowStackTap, tappedAtMs: Int,
                                 decidedAtMs: Int) -> CampaignScreenPresented {
        let since = { (at: Int?) in at.map { max(0, $0 - tappedAtMs) } }
        return CampaignScreenPresented(
            screen: presented.screen, render: CampaignScreenPresented.Render(rawValue: presented.render.rawValue) ?? .fallback,
            miss: CampaignScreenPresented.Miss(rawValue: presented.miss.rawValue) ?? .notPrepared,
            fallbackReason: presented.fallbackReason.flatMap { CampaignScreenPresented.FallbackReason(rawValue: $0.rawValue) }, factsMs: tap.factsMs,
            registerMs: tap.sinceTapMs, decideMs: max(0, decidedAtMs - tappedAtMs), readyMs: since(presented.readyAtMs),
            presentMs: since(presented.presentAtMs), presentedMs: since(presented.presentedAtMs))
    }

    public static func request(_ choice: CampaignScreenChoice, set: CampaignSet, source: String? = nil, facts: [String: RemoteScreenFact],
                               personTier: String?, assignmentSource: String?, storefront: String?) -> RemoteScreenRequest? {
        guard let spec = spec(choice.screen) else { return nil }
        let tier = set.placementOfferings[choice.placement] == nil
            ? RemoteScreenPricing.tier(ladder(set.priceTiers), personTier: personTier, assignmentSource: assignmentSource, storefront: storefront)
            : nil
        return RemoteScreenRequest(screen: spec, screens: specs(set), placement: choice.placement, source: source,
                                   campaign: choice.campaign, priceTier: tier?.id, offering: set.placementOfferings[choice.placement] ?? tier?.offering,
                                   setVersion: choice.setVersion, assignmentSource: assignmentSource, facts: facts)
    }
}

extension AppGrowStack {
    public var startEvent: RemoteScreenEvent {
        RemoteScreenEvent(name: "sdk_start", props: ScreenObject([("sdk", .string("appgrowstack")), ("ms", .int(startMs))]))
    }

    public func screenBundles(store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore()) -> RemoteScreenBundles {
        RemoteScreenBundles(fetcher: AppGrowStackScreenBundleFetcher(stack: self), store: store)
    }
}

#if canImport(WebKit)
extension AppGrowStack {
    @MainActor
    public func remoteScreenHost(purchasing: (any RemoteScreenPurchasing)?, actions: [RemoteScreenAppAction] = [],
                                 urlHosts: Set<String> = [], store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore(),
                                 paywallCount: (@MainActor () -> Int)? = nil,
                                 record: @escaping @Sendable (RemoteScreenEvent) -> Void) -> RemoteScreenHost {
        record(startEvent)
        return RemoteScreenHost(bundles: screenBundles(store: store), purchasing: purchasing, actions: actions, urlHosts: urlHosts,
                                paywallCount: paywallCount, record: record)
    }
}
#endif

#if canImport(WebKit)
@MainActor
public final class AppGrowStackRemoteScreens {
    public let stack: AppGrowStack
    public let campaigns: CampaignEngine
    public let host: RemoteScreenHost
    private let assignment: AppGrowStackAssignment?
    private let storefront: @Sendable () async -> String?
    private var choices: [String: CampaignScreenChoice] = [:]
    private var country: String??

    init(stack: AppGrowStack, campaigns: CampaignEngine, host: RemoteScreenHost, assignment: AppGrowStackAssignment?,
         storefront: @escaping @Sendable () async -> String?) {
        self.stack = stack
        self.campaigns = campaigns
        self.host = host
        self.assignment = assignment
        self.storefront = storefront
    }

    private static func key(_ placement: String, _ campaign: String?) -> String { "\(placement)\u{1F}\(campaign ?? "")" }

    func resolve(_ placement: String, source: String? = nil, _ facts: [String: RemoteScreenFact]) async
        -> (CampaignScreenChoice, RemoteScreenRequest)? {
        let decision = await campaigns.decideScreen(placement: placement, facts: facts.mapValues(AppGrowStackScreenMapping.campaignValue))
        guard case .show(let choice) = decision, let request = await request(choice, source: source, facts) else { return nil }
        choices[Self.key(placement, choice.campaign)] = choice
        return (choice, request)
    }

    func peek(_ placement: String, source: String? = nil, _ facts: [String: RemoteScreenFact]) async -> RemoteScreenRequest? {
        let decision = await campaigns.peekScreen(placement: placement, facts: facts.mapValues(AppGrowStackScreenMapping.campaignValue))
        guard case .show(let choice) = decision else { return nil }
        return await request(choice, source: source, facts)
    }

    private func request(_ choice: CampaignScreenChoice, source: String?, _ facts: [String: RemoteScreenFact]) async -> RemoteScreenRequest? {
        guard let set = campaigns.set else { return nil }
        return AppGrowStackScreenMapping.request(choice, set: set, source: source, facts: facts, personTier: stack.priceTier,
                                                 assignmentSource: assignment?.source, storefront: await storefrontCountry())
    }

    private func storefrontCountry() async -> String? {
        if let country { return country }
        let read = await storefront()
        country = .some(read)
        return read
    }

    public func visible(_ placement: String, source: String? = nil, facts: [String: AppGrowStackFact] = [:]) async {
        guard let request = await peek(placement, source: source, facts.mapValues(AppGrowStackScreenMapping.fact)),
              !request.screen.kind.isInline else { return }
        await host.hold(request)
    }

    func handle(_ placement: String, source: String?, _ facts: [String: AppGrowStackFact], tap: AppGrowStackTap = AppGrowStackTap(),
                _ completion: @escaping @MainActor @Sendable (AppGrowStackPlacementResult) -> Void) {
        let clock = host.opener.clock
        let registeredAtMs = clock.nowMs()
        let tappedAtMs = registeredAtMs - tap.sinceTapMs
        Task { @MainActor in
            guard let (choice, request) = await resolve(placement, source: source, facts.mapValues(AppGrowStackScreenMapping.fact)),
                  !request.screen.kind.isInline else { return completion(.skipped) }
            let decidedAtMs = clock.nowMs()
            let result = await host.present(request, registeredAtMs: registeredAtMs) { [campaigns] presented in
                campaigns.screenPresented(choice, AppGrowStackScreenMapping.presented(presented, tap: tap, tappedAtMs: tappedAtMs,
                                                                                      decidedAtMs: decidedAtMs))
            }
            choices[Self.key(placement, choice.campaign)] = nil
            switch result {
            case .purchased:
                await campaigns.screenFinished(choice, purchased: true)
                completion(.purchased)
            case .closed:
                await campaigns.screenFinished(choice, purchased: false)
                completion(.closed)
            case .skipped:
                completion(.skipped)
            }
        }
    }

    func shown(_ request: RemoteScreenRequest) {
        guard let choice = choices[Self.key(request.placement, request.campaign)] else { return }
        if request.screen.kind == .paywall, let tier = request.priceTier, tier == stack.priceTier { stack.exposePriceTier() }
        Task { @MainActor in await campaigns.screenShown(choice) }
    }

    public func preview(_ raw: String?) {
        campaigns.preview = stack.app.environment.isSandbox ? CampaignPreview.parse(raw) : .none
    }

    public func refresh() async {
        country = nil
        await stack.refreshSegments(assignment: assignment, storefront: await storefrontCountry())
        await campaigns.refresh()
        guard let set = campaigns.set else { return }
        host.dropStale(keeping: Set(AppGrowStackScreenMapping.specs(set).values.map(\.sha256)))
        await host.prefetch(Array(AppGrowStackScreenMapping.specs(set).values))
    }
}

extension AppGrowStack {
    @MainActor public func useRemoteScreens(campaigns: CampaignEngine, host: RemoteScreenHost, assignment: AppGrowStackAssignment?,
                                 storefront: @escaping @Sendable () async -> String? = { await AppGrowStack.storefrontCountry() })
        -> AppGrowStackRemoteScreens {
        let screens = AppGrowStackRemoteScreens(stack: self, campaigns: campaigns, host: host, assignment: assignment,
                                                storefront: storefront)
        screens.preview(launchPreview())
        placementHandler = { [weak screens] placement, source, facts, tap, completion in
            guard let screens else { return completion(.skipped) }
            screens.handle(placement, source: source, facts, tap: tap, completion)
        }
        host.onShown = { [weak screens] request in screens?.shown(request) }
        host.inlineResolver = { [weak screens] placement, facts in
            guard let resolved = await screens?.resolve(placement, facts), resolved.1.screen.kind.isInline else { return nil }
            return resolved.1
        }
        host.visibleResolver = { [weak screens] placement, source, facts in
            guard let request = await screens?.peek(placement, source: source, facts), !request.screen.kind.isInline else { return nil }
            return request
        }
        return screens
    }

    public static func storefrontCountry() async -> String? {
        #if canImport(StoreKit)
        await Storefront.current?.countryCode
        #else
        nil
        #endif
    }
}
#endif
