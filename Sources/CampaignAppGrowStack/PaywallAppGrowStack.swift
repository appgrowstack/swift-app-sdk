import AppGrowStackCore
import CampaignCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
#if canImport(WebKit)
import CampaignWebKit
#endif

public struct AppGrowStackOfferWindowServer: OfferWindowServer {
    let stack: AppGrowStack

    public init(stack: AppGrowStack) {
        self.stack = stack
    }

    func request(_ method: String, _ path: String, body: [String: Any]? = nil) -> URLRequest {
        var request = stack.request(method, "/v1/pricing/offer-windows\(path)", sdk: CampaignSDK.name, version: CampaignSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    static func millis(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func offerPath(_ offerID: String) -> String {
        "/" + (offerID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? offerID)
    }

    func startRequest(_ offerID: String, startedAt: Date) -> URLRequest {
        request("PUT", Self.offerPath(offerID), body: ["started_at": Self.millis(startedAt)])
    }

    func useRequest(_ offerID: String, purchase: OfferWindowPurchase, purchasedAt: Date) -> URLRequest {
        var body: [String: Any] = ["product_id": purchase.productID, "purchased_at": Self.millis(purchasedAt)]
        if purchase.store == .playStore, let basePlan = purchase.basePlan { body["base_plan"] = basePlan }
        return request("POST", Self.offerPath(offerID) + "/use", body: body)
    }

    public func start(_ offerID: String, startedAt: Date) async -> OfferWindowStartAnswer {
        guard let (data, response) = try? await stack.send(startRequest(offerID, startedAt: startedAt)) else { return .failed }
        if response.statusCode == 404 { return .noPerson }
        guard response.statusCode == 200, let window = Self.window(data) else { return .failed }
        return .window(window)
    }

    public func list() async -> [OfferWindow]? {
        guard let (data, response) = try? await stack.send(request("GET", "")), response.statusCode == 200,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let items = object["windows"] as? [[String: Any]] else {
            return nil
        }
        return items.compactMap(OfferWindow.init(json:))
    }

    public func use(_ offerID: String, purchase: OfferWindowPurchase, purchasedAt: Date) async -> OfferWindow? {
        guard let (data, response) = try? await stack.send(useRequest(offerID, purchase: purchase, purchasedAt: purchasedAt)),
              response.statusCode == 200 else { return nil }
        return Self.window(data)
    }

    public func clear() async -> Bool {
        guard let (_, response) = try? await stack.send(request("DELETE", "")) else { return false }
        return (200..<300).contains(response.statusCode)
    }

    static func window(_ data: Data) -> OfferWindow? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap(OfferWindow.init(json:))
    }
}

extension AppGrowStack {
    public static let bundledCampaignsResource = "appgrowstack-campaigns"

    public func offerWindows(store: any OfferWindowStore = UserDefaultsOfferWindowStore()) -> OfferWindows {
        OfferWindows(server: AppGrowStackOfferWindowServer(stack: self), store: store, now: clock.read)
    }

    public static func bundledCampaigns(_ bundle: Bundle = .main) -> @Sendable () -> Data? {
        let url = bundle.url(forResource: bundledCampaignsResource, withExtension: "json")
        return { url.flatMap { try? Data(contentsOf: $0) } }
    }

    @MainActor
    public func paywall(runtime: CampaignRuntime, presenter: any PaywallPresenting, purchases: AppGrowStackPurchases,
                        offerWindows: OfferWindows? = nil, bundled: @escaping @Sendable () -> Data? = AppGrowStack.bundledCampaigns(),
                        publicKeys: [CampaignSigningKey] = [], record: @escaping @Sendable (RemoteScreenEvent) -> Void) -> Paywall {
        let windows = offerWindows ?? self.offerWindows()
        let paywall = Paywall(runtime: runtime, presenter: presenter, purchasing: purchases.purchasing, entitlements: purchases.entitlements,
                              offerWindows: windows, bundled: bundled, publicKeys: publicKeys, now: clock.read, record: record)
        Task { await windows.sync() }
        return paywall
    }
}

#if canImport(WebKit)
extension AppGrowStack {
    @MainActor
    public func paywall(runtime: CampaignRuntime, host: RemoteScreenHost, purchases: AppGrowStackPurchases, offerWindows: OfferWindows? = nil,
                        bundled: @escaping @Sendable () -> Data? = AppGrowStack.bundledCampaigns(), publicKeys: [CampaignSigningKey] = [],
                        record: @escaping @Sendable (RemoteScreenEvent) -> Void) -> Paywall {
        paywall(runtime: runtime, presenter: host, purchases: purchases, offerWindows: offerWindows, bundled: bundled, publicKeys: publicKeys,
                record: record)
    }
}
#endif
