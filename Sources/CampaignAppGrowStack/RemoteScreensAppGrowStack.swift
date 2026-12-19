import AppGrowStackCore
import CampaignCore
import Foundation
import PurchasesAppGrowStack
#if canImport(StoreKit)
import StoreKit
#endif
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
        RemoteScreenEvent(name: "sdk_start", props: ScreenObject([("sdk", .string("appgrowstack")), ("ms", .int(startMs))]))
    }

    public func screenBundles(store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore()) -> RemoteScreenBundles {
        RemoteScreenBundles(fetcher: AppGrowStackScreenBundleFetcher(stack: self), store: store)
    }

    public func campaignPricing(assignment: AppGrowStackAssignment?,
                                storefront: @escaping @Sendable () async -> String? = { await AppGrowStack.storefrontCountry() })
        -> CampaignPricing {
        CampaignPricing(
            personTier: { [self] in priceTier },
            assignmentSource: assignment?.source,
            storefront: storefront,
            refresh: { [self] country in await refreshSegments(assignment: assignment, storefront: country) },
            exposed: { [self] _ in exposePriceTier() })
    }

    public static func storefrontCountry() async -> String? {
        #if canImport(StoreKit)
        await Storefront.current?.countryCode
        #else
        nil
        #endif
    }
}

#if canImport(WebKit)
extension AppGrowStack {
    @MainActor
    public func remoteScreenHost(purchases: AppGrowStackPurchases?, actions: [RemoteScreenAppAction] = [],
                                 urlHosts: Set<String> = [], store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore(),
                                 paywallCount: (@MainActor () -> Int)? = nil,
                                 record: @escaping @Sendable (RemoteScreenEvent) -> Void) -> RemoteScreenHost {
        record(startEvent)
        return RemoteScreenHost(bundles: screenBundles(store: store), purchasing: purchases?.purchasing, entitlements: purchases?.entitlements,
                                actions: actions, urlHosts: urlHosts,
                                paywallCount: paywallCount, record: record)
    }

    @MainActor
    public func campaignRuntime(campaigns: CampaignEngine, host: RemoteScreenHost, assignment: AppGrowStackAssignment?,
                                facts: CampaignFacts = CampaignFacts(),
                                storefront: @escaping @Sendable () async -> String? = { await AppGrowStack.storefrontCountry() })
        -> CampaignRuntime {
        let runtime = CampaignRuntime(engine: campaigns, screens: host, facts: facts,
                                      pricing: campaignPricing(assignment: assignment, storefront: storefront))
        onPreview { [weak runtime] link in
            let preview = CampaignPreview(link.campaigns.map { CampaignPreview.Entry(campaign: $0.campaign, screen: $0.screen) })
            Task { @MainActor in runtime?.preview(preview) }
        }
        return runtime
    }
}
#endif
