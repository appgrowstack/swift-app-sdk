import AppGrowStackCore
import Foundation
import PurchasesCore
import RulesCore

public struct AppGrowStackEntitlementFailure: Error, Sendable, Hashable {
    public let status: Int

    public init(status: Int) {
        self.status = status
    }
}

public struct AppGrowStackEntitlementServer: EntitlementServer {
    public static let batch = 20

    let stack: AppGrowStack

    public init(stack: AppGrowStack) {
        self.stack = stack
    }

    func sendRequests(_ transactions: [StoreTransaction]) -> [URLRequest] {
        var requests: [URLRequest] = []
        for store in [StoreName.appStore, .playStore] {
            let group = transactions.filter { $0.store == store && !$0.signed.isEmpty }
            for start in stride(from: 0, to: group.count, by: Self.batch) {
                let chunk = group[start..<min(start + Self.batch, group.count)]
                let (path, body): (String, [String: Any]) = switch store {
                case .appStore: ("/v1/entitlements/transactions", ["transactions": chunk.map(\.signed)])
                case .playStore: ("/v1/entitlements/google/purchases",
                                  ["purchases": chunk.map { ["purchase_token": $0.signed, "product_id": $0.productID] }])
                }
                guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { continue }
                var request = stack.request("POST", path, sdk: PurchasesSDK.name, version: PurchasesSDK.version)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = data
                request.timeoutInterval = 15
                requests.append(request)
            }
        }
        return requests
    }

    public func read() async -> ServerEntitlement? {
        await stack.me.refresh(force: true).contains(.entitlement) ? latest?.entitlement : nil
    }

    public var latest: EntitlementCache? {
        stack.me.saved.entitlement.flatMap { saved in
            Self.entitlement(saved.value).map { EntitlementCache(entitlement: $0, readAt: saved.readAt) }
        }
    }

    public func changes() -> AsyncStream<Void> { stack.me.changes }

    public func forget() { stack.me.forget(.entitlement) }

    static func entitlement(_ json: JSONValue) -> ServerEntitlement? {
        (json.foundation as? [String: Any]).flatMap(ServerEntitlement.init(json:))
    }

    public func send(_ transactions: [StoreTransaction]) async -> ServerEntitlement? {
        let requests = sendRequests(transactions)
        if requests.isEmpty { return await read() }
        var last: ServerEntitlement?
        for request in requests {
            guard let answer = await answer(request) else { return nil }
            last = answer
        }
        return last
    }

    private func answer(_ request: URLRequest) async -> ServerEntitlement? {
        guard let (data, response) = try? await stack.send(request), (200..<300).contains(response.statusCode),
              let json = JSONValue.parse(data), let entitlement = Self.entitlement(json) else { return nil }
        stack.me.put(entitlement: json)
        return entitlement
    }
}

public struct AppGrowStackOfferSigner: PurchaseOfferSigning {
    let stack: AppGrowStack

    public init(stack: AppGrowStack) {
        self.stack = stack
    }

    func request(productID: String, offerID: String, appAccountToken: UUID?) -> URLRequest {
        var body: [String: String] = ["product_id": productID, "offer_id": offerID]
        if let appAccountToken { body["app_account_token"] = appAccountToken.uuidString.lowercased() }
        var request = stack.request("POST", "/v1/pricing/offer-signatures", sdk: PurchasesSDK.name, version: PurchasesSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        request.timeoutInterval = 10
        return request
    }

    public func signature(productID: String, offerID: String, appAccountToken: UUID?) async throws -> PromotionalOfferSignature {
        let (data, response) = try await stack.send(request(productID: productID, offerID: offerID, appAccountToken: appAccountToken))
        guard response.statusCode == 200 else { throw AppGrowStackEntitlementFailure(status: response.statusCode) }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let keyID = object["key_id"] as? String,
              let nonce = (object["nonce"] as? String).flatMap(UUID.init(uuidString:)), let timestamp = (object["timestamp"] as? NSNumber)?.intValue,
              let signature = (object["signature"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            throw AppGrowStackEntitlementFailure(status: 422)
        }
        return PromotionalOfferSignature(keyID: keyID, nonce: nonce, timestamp: timestamp, signature: signature)
    }
}

public struct UserDefaultsEntitlementStore: EntitlementStore, @unchecked Sendable {
    public static let cacheKey = "appgrowstack.entitlement.cache"
    public static let unsentKey = "appgrowstack.entitlement.unsent"
    public static let sentKeyKey = "appgrowstack.entitlement.sent"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var cache: EntitlementCache? {
        get { defaults.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(EntitlementCache.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.cacheKey) }
    }

    public var unsent: [StoreTransaction] {
        get { defaults.data(forKey: Self.unsentKey).flatMap { try? JSONDecoder().decode([StoreTransaction].self, from: $0) } ?? [] }
        nonmutating set { defaults.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: Self.unsentKey) }
    }

    public var sentKey: String? {
        get { defaults.string(forKey: Self.sentKeyKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.sentKeyKey) }
    }
}

public final class AppGrowStackPurchases: Sendable {
    public let purchasing: any StorePurchasing
    public let entitlements: EntitlementResolver

    public init(stack: AppGrowStack, purchasing: Purchasing, store: any EntitlementStore = UserDefaultsEntitlementStore(),
                catalog: @escaping @Sendable () -> PurchaseCatalog, overriding: (any EntitlementOverriding)? = nil,
                server: (any EntitlementServer)? = nil, track: @escaping @Sendable (PurchasesEvent) -> Void = { _ in }) {
        let made = purchasing.make(stack.purchasingContext(catalog: catalog))
        self.purchasing = made
        self.entitlements = EntitlementResolver(purchasing: made, server: server ?? AppGrowStackEntitlementServer(stack: stack), store: store,
                                                catalog: catalog, overriding: overriding, now: stack.clock.read, track: track)
    }
}

extension AppGrowStack {
    public func purchasingContext(catalog: @escaping @Sendable () -> PurchaseCatalog) -> PurchasingContext {
        PurchasingContext(installID: installID, now: clock.read, catalog: catalog, offerSigner: AppGrowStackOfferSigner(stack: self))
    }

    public func purchases(_ purchasing: Purchasing, store: any EntitlementStore = UserDefaultsEntitlementStore(),
                          catalog: @escaping @Sendable () -> PurchaseCatalog, overriding: (any EntitlementOverriding)? = nil,
                          track: @escaping @Sendable (PurchasesEvent) -> Void = { _ in }) -> AppGrowStackPurchases {
        AppGrowStackPurchases(stack: self, purchasing: purchasing, store: store, catalog: catalog, overriding: overriding, track: track)
    }
}
