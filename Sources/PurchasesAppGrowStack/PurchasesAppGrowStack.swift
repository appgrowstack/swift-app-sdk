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
    static let resultsHeaderName = "AppGrowStack-Purchase-Results"
    static let refreshHeaderName = "AppGrowStack-Purchase-Refresh"

    private struct Batch {
        let transactions: [StoreTransaction]
        let isRefresh: Bool
    }

    let stack: AppGrowStack

    public init(stack: AppGrowStack) {
        self.stack = stack
    }

    private static func batches(_ transactions: [StoreTransaction], isRefresh: Bool) -> [Batch] {
        [StoreName.appStore, .playStore].flatMap { store in
            let group = transactions.filter { $0.store == store && !$0.signed.isEmpty }
            return stride(from: 0, to: group.count, by: batch).map {
                Batch(transactions: Array(group[$0..<min($0 + batch, group.count)]), isRefresh: isRefresh)
            }
        }
    }

    private func request(_ batch: Batch, person: String?) -> URLRequest {
        let (path, body): (String, [String: Any]) = switch batch.transactions[0].store {
        case .appStore: ("/v1/entitlements/transactions", ["transactions": batch.transactions.map(\.signed)])
        case .playStore: ("/v1/entitlements/google/purchases", ["purchases": batch.transactions.map { ["purchase_token": $0.signed, "product_id": $0.productID] }])
        }
        var request = stack.request("POST", path, sdk: PurchasesSDK.name, version: PurchasesSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: Self.resultsHeaderName)
        request.setValue(batch.isRefresh ? "1" : nil, forHTTPHeaderField: Self.refreshHeaderName)
        request.setValue(person, forHTTPHeaderField: AppGrowStack.personHeaderName)
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        request.timeoutInterval = 15
        return request
    }

    public var person: String? { stack.adoptedPerson }

    public var readsPurchases: Bool { stack.personHeader == nil }

    public func mergedPeople(from: Set<String>) async -> Set<String> { await stack.findMergedPeople(from: from) }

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

    public func send(_ transactions: [StoreTransaction], person: String?, taken: [StoreTransaction]) async -> EntitlementSending {
        let header = stack.personHeader
        guard stack.adoptedPerson == person else { return EntitlementSending(answer: nil, unsent: transactions + taken) }
        let batches = Self.batches(transactions, isRefresh: false) + Self.batches(taken, isRefresh: true)
        if batches.isEmpty {
            let answer = await read()
            return EntitlementSending(answer: answer, unsent: answer == nil ? transactions + taken : [])
        }
        var received: [JSONValue] = []
        var postponed: [PostponedTransaction] = []
        var later: [StoreTransaction] = []
        var rejected: [RejectedTransaction] = []
        sending: for (number, batch) in batches.enumerated() {
            let results: [Result]
            switch await post(batch, person: header) {
            case .received(let answer, let each):
                received.append(answer)
                results = each
            case .refused:
                later += batch.transactions
                continue
            case .unreachable:
                later += batches[number...].flatMap(\.transactions)
                break sending
            }
            for (index, transaction) in batch.transactions.enumerated() {
                switch results.indices.contains(index) ? results[index] : .retryLater("unknown") {
                case .accepted: break
                case .rejected(let reason): rejected.append(RejectedTransaction(transaction: transaction, reason: reason))
                case .retryLater(let reason): postponed.append(PostponedTransaction(transaction: transaction, reason: reason))
                }
            }
        }
        let decisive = header == nil ? received.last : Self.strongest(received)
        if let decisive, header == stack.personHeader { stack.me.put(entitlement: decisive) }
        return EntitlementSending(answer: decisive.flatMap(Self.entitlement), unsent: later, postponed: postponed, rejected: rejected)
    }

    private static func strongest(_ answers: [JSONValue]) -> JSONValue? {
        func strength(_ answer: JSONValue) -> Date {
            guard let entitlement = entitlement(answer), entitlement.active else { return .distantPast }
            return entitlement.graceUntil ?? entitlement.expiresAt ?? .distantFuture
        }
        return answers.max { strength($0) < strength($1) }
    }

    private enum Result {
        case accepted
        case rejected(String)
        case retryLater(String)

        init(_ json: JSONValue) {
            self = switch json.object?["status"]?.string {
            case "accepted": .accepted
            case "rejected": .rejected(json.object?["reason"]?.string ?? "unknown")
            default: .retryLater(json.object?["reason"]?.string ?? "unknown")
            }
        }
    }

    private enum Reply {
        case received(JSONValue, [Result])
        case refused
        case unreachable
    }

    private func post(_ batch: Batch, person: String?) async -> Reply {
        guard person == stack.personHeader, let (data, response) = try? await stack.send(request(batch, person: person)),
              person == stack.personHeader else { return .unreachable }
        guard (200..<300).contains(response.statusCode), var answer = JSONValue.parse(data)?.object else { return .refused }
        let results = answer.removeValue(forKey: "results")?.array ?? []
        guard Self.entitlement(.object(answer)) != nil else { return .refused }
        return .received(.object(answer), results.map(Result.init))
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

public final class UserDefaultsEntitlementStore: EntitlementStore, @unchecked Sendable {
    public static let recordKey = "appgrowstack.entitlement.record"

    private enum KeyBefore {
        static let cache = "appgrowstack.entitlement.cache"
        static let unsent = "appgrowstack.entitlement.unsent"
        static let sent = "appgrowstack.entitlement.sent"
        static let all = [cache, unsent, sent]
    }

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var decoded: (data: Data, record: EntitlementRecord)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var record: EntitlementRecord {
        get {
            lock.withLock {
                guard let data = defaults.data(forKey: Self.recordKey) else { return recordBefore }
                if let decoded, decoded.data == data { return decoded.record }
                let record = (try? JSONDecoder().decode(EntitlementRecord.self, from: data)) ?? EntitlementRecord()
                decoded = (data, record)
                return record
            }
        }
        set {
            lock.withLock {
                guard let data = try? JSONEncoder().encode(newValue) else { return }
                defaults.set(data, forKey: Self.recordKey)
                decoded = (data, newValue)
                KeyBefore.all.forEach(defaults.removeObject)
            }
        }
    }

    private var recordBefore: EntitlementRecord {
        EntitlementRecord(cache: defaults.data(forKey: KeyBefore.cache).flatMap { try? JSONDecoder().decode(EntitlementCache.self, from: $0) },
                          unsent: defaults.data(forKey: KeyBefore.unsent).flatMap { try? JSONDecoder().decode([StoreTransaction].self, from: $0) } ?? [],
                          sentKey: defaults.string(forKey: KeyBefore.sent))
    }
}

public final class AppGrowStackPurchases: Sendable {
    public let purchasing: any StorePurchasing
    public let entitlements: EntitlementResolver

    public init(stack: AppGrowStack, purchasing: Purchasing, store: any EntitlementStore = UserDefaultsEntitlementStore(),
                catalog: @escaping @Sendable () -> PurchaseCatalog, overriding: (any EntitlementOverriding)? = nil,
                app: (any AppEntitlementReading)? = nil, grace: TimeInterval = EntitlementResolver.grace, server: (any EntitlementServer)? = nil, track: @escaping @Sendable (PurchasesEvent) -> Void = { _ in }) {
        let made = purchasing.make(stack.purchasingContext(catalog: catalog))
        self.purchasing = made
        let entitlements = EntitlementResolver(purchasing: made, server: server ?? AppGrowStackEntitlementServer(stack: stack), store: store,
                                               catalog: catalog, overriding: overriding, app: app, grace: grace,
                                               appVersion: "\(stack.app.version) (\(stack.app.build))", now: stack.clock.read, track: track)
        self.entitlements = entitlements
        stack.onPersonChange { [weak entitlements] in entitlements?.personChanged() }
    }
}

extension AppGrowStack {
    public func purchasingContext(catalog: @escaping @Sendable () -> PurchaseCatalog) -> PurchasingContext {
        PurchasingContext(installID: installID, now: clock.read, catalog: catalog, offerSigner: AppGrowStackOfferSigner(stack: self))
    }

    public func purchases(_ purchasing: Purchasing, store: any EntitlementStore = UserDefaultsEntitlementStore(),
                          catalog: @escaping @Sendable () -> PurchaseCatalog, overriding: (any EntitlementOverriding)? = nil,
                          app: (any AppEntitlementReading)? = nil, grace: TimeInterval = EntitlementResolver.grace,
                          track: @escaping @Sendable (PurchasesEvent) -> Void = { _ in }) -> AppGrowStackPurchases {
        AppGrowStackPurchases(stack: self, purchasing: purchasing, store: store, catalog: catalog, overriding: overriding, app: app,
                              grace: grace, track: track)
    }
}
