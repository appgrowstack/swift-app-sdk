import AppGrowStackCore
import CampaignCore
import ConfigAppGrowStack
import Foundation
import PurchasesAppGrowStack
#if canImport(WebKit)
import CampaignWebKit
#endif

public struct AppGrowStackScreenBundleFetcher: RemoteScreenBundleFetching {
    let stack: AppGrowStack

    public init(stack: AppGrowStack) {
        self.stack = stack
    }

    func request(sha256: String) -> URLRequest {
        var request = stack.request("GET", "/v1/screens/bundles/\(stack.publicKey)/\(sha256)", sdk: CampaignSDK.name,
                                    version: CampaignSDK.version)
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

extension AppGrowStack {
    public var startEvent: RemoteScreenEvent {
        RemoteScreenEvent(name: "sdk_start", props: ["sdk": .string("appgrowstack"), "ms": .int(startMs)])
    }

    static func misconfiguredEvent(_ reason: AppGrowStackMisconfiguration) -> RemoteScreenEvent {
        RemoteScreenEvent(name: "sdk_misconfigured", props: ["sdk": .string("appgrowstack"), "reason": .string(reason.rawValue)])
    }

    public func screenBundles(store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore()) -> RemoteScreenBundles {
        RemoteScreenBundles(fetcher: AppGrowStackScreenBundleFetcher(stack: self), store: store)
    }

    public var campaignPricing: CampaignPricing {
        CampaignPricing(
            personTier: { [self] in priceTier },
            assignmentSource: { [self] in priceTier == nil ? nil : await assignment()?.source },
            storefront: storefront,
            refresh: { [self] _ in await me.refresh() },
            exposed: { [self] _ in exposePriceTier() })
    }
}

#if canImport(WebKit)
extension AppGrowStack {
    @MainActor
    public func remoteScreenHost(purchases: AppGrowStackPurchases?, actions: [RemoteScreenAppAction] = [],
                                 urlHosts: Set<String> = [], store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore(),
                                 paywallCount: (@MainActor () -> Int)? = nil, userToken: (@Sendable () async -> String?)? = nil,
                                 applies: [RemoteScreenAppApply] = [],
                                 record: @escaping @Sendable (RemoteScreenEvent) -> Void) -> RemoteScreenHost {
        record(startEvent)
        if let misconfiguration { record(Self.misconfiguredEvent(misconfiguration)) }
        let host = RemoteScreenHost(bundles: screenBundles(store: store), purchasing: purchases?.purchasing, entitlements: purchases?.entitlements,
                                    actions: actions, urlHosts: urlHosts,
                                    paywallCount: paywallCount, surfaces: userToken.map(screenSurfaces(userToken:)), applies: applies,
                                    record: record)
        onPersonChange { [weak host] in
            guard Thread.isMainThread else {
                Task { @MainActor in host?.personChanged() }
                return
            }
            MainActor.assumeIsolated { host?.personChanged() }
        }
        return host
    }

    @MainActor
    public func campaignRuntime(campaigns: CampaignEngine, host: RemoteScreenHost, facts: CampaignFacts = CampaignFacts())
        -> CampaignRuntime {
        let runtime = CampaignRuntime(engine: campaigns, screens: host, facts: facts, pricing: campaignPricing)
        onPreview { [weak runtime] link in
            let preview = CampaignPreview(link.campaigns.map { CampaignPreview.Entry(campaign: $0.campaign, screen: $0.screen) })
            Task { @MainActor in runtime?.preview(preview) }
        }
        return runtime
    }
}
#endif
