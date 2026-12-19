import Foundation
import PurchasesCore

package struct StoreKitProduct: Sendable, Hashable {
    package enum Kind: Sendable, Hashable {
        case autoRenewable, nonRenewable, nonConsumable, consumable
    }

    package let id: String
    package let kind: Kind
    package let displayPrice: String
    package let price: Decimal
    package let currencyCode: String?
    package let period: PurchasePeriod?
    package let introOffer: PurchaseIntroOffer?
    package let introEligible: Bool

    package init(id: String, kind: Kind, displayPrice: String, price: Decimal, currencyCode: String?, period: PurchasePeriod? = nil,
                 introOffer: PurchaseIntroOffer? = nil, introEligible: Bool = false) {
        self.id = id
        self.kind = kind
        self.displayPrice = displayPrice
        self.price = price
        self.currencyCode = currencyCode
        self.period = period
        self.introOffer = introOffer
        self.introEligible = introEligible
    }
}

package enum StoreKitVerified: Sendable, Hashable {
    case verified(StoreTransaction)
    case unverified(StoreTransaction)

    package var transaction: StoreTransaction? {
        if case .verified(let transaction) = self { transaction } else { nil }
    }
}

package enum StoreKitPurchaseResult: Sendable, Hashable {
    case success(StoreKitVerified)
    case userCancelled
    case pending
}

package struct StoreKitPromotional: Sendable, Hashable {
    package let offerID: String
    package let signature: PromotionalOfferSignature

    package init(offerID: String, signature: PromotionalOfferSignature) {
        self.offerID = offerID
        self.signature = signature
    }
}

package struct StoreKitPurchaseOptions: Sendable, Hashable {
    package var appAccountToken: UUID?
    package var promotional: StoreKitPromotional?
    package var winBackOfferID: String?

    package init(appAccountToken: UUID? = nil, promotional: StoreKitPromotional? = nil, winBackOfferID: String? = nil) {
        self.appAccountToken = appAccountToken
        self.promotional = promotional
        self.winBackOfferID = winBackOfferID
    }
}

package protocol StoreKitClient: Sendable {
    func products(_ ids: Set<String>) async throws(PurchaseFailure) -> [StoreKitProduct]
    func purchase(productID: String, options: StoreKitPurchaseOptions) async throws(PurchaseFailure) -> StoreKitPurchaseResult
    func sync() async throws(PurchaseFailure)
    func currentEntitlements() async -> [StoreKitVerified]
    func updates() -> AsyncStream<StoreKitVerified>
}

public final class StoreKitPurchasing: StorePurchasing, @unchecked Sendable {
    private let catalog: @Sendable () -> PurchaseCatalog
    private let client: any StoreKitClient
    private let appAccountToken: UUID?
    private let offerSigner: (any PurchaseOfferSigning)?
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var loaded: [String: StoreKitProduct] = [:]

    #if canImport(StoreKit)
    public convenience init(catalog: @escaping @Sendable () -> PurchaseCatalog, appAccountToken: UUID? = nil, offerSigner: (any PurchaseOfferSigning)? = nil,
                            now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(catalog: catalog, client: LiveStoreKitClient(), appAccountToken: appAccountToken, offerSigner: offerSigner, now: now)
    }
    #endif

    package init(catalog: @escaping @Sendable () -> PurchaseCatalog, client: any StoreKitClient, appAccountToken: UUID? = nil,
                 offerSigner: (any PurchaseOfferSigning)? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.catalog = catalog
        self.client = client
        self.appAccountToken = appAccountToken
        self.offerSigner = offerSigner
        self.now = now
    }

    @discardableResult
    public func prefetch() async -> Bool {
        (try? await load(catalog().iosProducts)) != nil
    }

    public func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        let entries = (catalog().packages(id) ?? []).filter { $0.ios != nil }
        guard !entries.isEmpty else { throw .productNotFound }
        let products = try await load(Set(entries.compactMap(\.ios)))
        let packages = entries.compactMap { entry in entry.ios.flatMap { products[$0] }.map { Self.package(entry, $0, offering: id) } }
        guard !packages.isEmpty else { throw .productNotFound }
        return PurchaseOffering(id: id, packages: packages)
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        var options = StoreKitPurchaseOptions(appAccountToken: appAccountToken)
        switch option {
        case .promotional(let offerID):
            guard let offerSigner else { return .failed(.notAllowed) }
            guard let signature = try? await offerSigner.signature(productID: package.productID, offerID: offerID, appAccountToken: appAccountToken)
            else { return .failed(.network) }
            options.promotional = StoreKitPromotional(offerID: offerID, signature: signature)
        case .winBack(let offerID):
            options.winBackOfferID = offerID
        case .playOffer:
            return .failed(.notAllowed)
        case nil:
            break
        }
        do {
            return Self.outcome(try await client.purchase(productID: package.productID, options: options))
        } catch {
            return .failed(error)
        }
    }

    public func restore() async -> RestoreOutcome {
        do {
            try await client.sync()
        } catch {
            return .failed(error)
        }
        let restored = await client.currentEntitlements().compactMap(\.transaction).filter { catalog().owns($0.productID) }
        return restored.isEmpty ? .nothingToRestore : .restored(restored)
    }

    public func currentTransactions() async -> [StoreTransaction] {
        await client.currentEntitlements().compactMap(\.transaction)
    }

    public func transactionUpdates() -> AsyncStream<StoreTransaction> {
        let source = client.updates()
        return AsyncStream { continuation in
            let task = Task {
                for await item in source {
                    if let transaction = item.transaction { continuation.yield(transaction) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func storeEntitlement() async -> StoreEntitlement? {
        StoreEntitlement.strongest(await currentTransactions(), products: catalog().iosProducts, now: now())
    }

    private func load(_ ids: Set<String>) async throws(PurchaseFailure) -> [String: StoreKitProduct] {
        let missing = lock.withLock { ids.subtracting(loaded.keys) }
        if !missing.isEmpty {
            let fetched = try await client.products(missing)
            lock.withLock { for product in fetched { loaded[product.id] = product } }
        }
        return lock.withLock { loaded.filter { ids.contains($0.key) } }
    }

    package static func package(_ entry: PurchaseCatalogPackage, _ product: StoreKitProduct, offering: OfferingID) -> PurchasePackage {
        PurchasePackage(
            id: entry.id, offering: offering, productID: product.id, plan: entry.plan, price: product.displayPrice,
            priceAmountMicros: product.currencyCode == nil ? nil : PurchasePackage.micros(product.price), currencyCode: product.currencyCode,
            period: product.period, introOffer: product.introOffer, introEligible: product.introEligible)
    }

    package static func outcome(_ result: StoreKitPurchaseResult) -> PurchaseOutcome {
        switch result {
        case .success(.verified(let transaction)): .purchased(transaction)
        case .success(.unverified): .failed(.verification)
        case .userCancelled: .cancelled
        case .pending: .pending
        }
    }
}

extension Purchasing {
    #if canImport(StoreKit)
    public static var storeKit: Purchasing {
        Purchasing { context in
            StoreKitPurchasing(catalog: context.catalog, appAccountToken: context.appAccountToken, offerSigner: context.offerSigner, now: context.now)
        }
    }
    #endif
}
