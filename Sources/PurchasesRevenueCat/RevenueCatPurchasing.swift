import Foundation
import PurchasesCore
import PurchasesStoreKit

package struct RevenueCatPackageInfo: Sendable, Hashable {
    package let id: String
    package let productID: String
    package let plan: PurchasePlan?
    package let displayPrice: String
    package let price: Decimal
    package let currencyCode: String?
    package let period: PurchasePeriod?
    package let introOffer: PurchaseIntroOffer?

    package init(id: String, productID: String, plan: PurchasePlan?, displayPrice: String, price: Decimal, currencyCode: String?,
                 period: PurchasePeriod? = nil, introOffer: PurchaseIntroOffer? = nil) {
        self.id = id
        self.productID = productID
        self.plan = plan
        self.displayPrice = displayPrice
        self.price = price
        self.currencyCode = currencyCode
        self.period = period
        self.introOffer = introOffer
    }
}

package enum RevenueCatPurchaseResult: Sendable, Hashable {
    case purchased(productID: String, transactionID: String?)
    case cancelled
    case pending
}

package struct RevenueCatEntitlementInfo: Sendable, Hashable {
    package let isActive: Bool
    package let productID: String
    package let expiresAt: Date?

    package init(isActive: Bool, productID: String, expiresAt: Date?) {
        self.isActive = isActive
        self.productID = productID
        self.expiresAt = expiresAt
    }
}

package protocol RevenueCatClient: Sendable {
    func offering(_ id: String) async throws(PurchaseFailure) -> [RevenueCatPackageInfo]?
    func introEligibility(_ productIDs: [String]) async -> [String: Bool]
    func purchase(offering: String, packageID: String, option: PurchaseOption?) async throws(PurchaseFailure) -> RevenueCatPurchaseResult
    func restore() async throws(PurchaseFailure) -> [String: RevenueCatEntitlementInfo]
    func entitlements() async -> [String: RevenueCatEntitlementInfo]
}

package protocol StoreTransactionReading: Sendable {
    func currentTransactions() async -> [StoreTransaction]
    func transactionUpdates() -> AsyncStream<StoreTransaction>
    func finish(_ transaction: StoreTransaction) async
}

public final class RevenueCatPurchasing: StorePurchasing, @unchecked Sendable {
    private let catalog: @Sendable () -> PurchaseCatalog
    private let client: any RevenueCatClient
    private let transactions: any StoreTransactionReading
    private let now: @Sendable () -> Date

    #if canImport(StoreKit)
    public convenience init(apiKey: String, appUserID: String? = nil, catalog: @escaping @Sendable () -> PurchaseCatalog, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(catalog: catalog, client: LiveRevenueCatClient(apiKey: apiKey, appUserID: appUserID),
                  transactions: StoreKitPurchasing(catalog: catalog, now: now), now: now)
    }
    #endif

    package init(catalog: @escaping @Sendable () -> PurchaseCatalog, client: any RevenueCatClient, transactions: any StoreTransactionReading,
                 now: @escaping @Sendable () -> Date = { Date() }) {
        self.catalog = catalog
        self.client = client
        self.transactions = transactions
        self.now = now
    }

    public func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        guard let found = try await client.offering(id.rawValue), !found.isEmpty else { throw .productNotFound }
        let products = catalog()
        let ordered = Self.ordered(found, catalog: products.packages(id))
        let eligibility = await client.introEligibility(ordered.filter { $0.introOffer != nil }.map(\.productID))
        let packages = ordered.compactMap { info -> PurchasePackage? in
            guard let plan = products.plan(productID: info.productID) ?? info.plan else { return nil }
            return PurchasePackage(
                id: info.id, offering: id, productID: info.productID, plan: plan, price: info.displayPrice,
                priceAmountMicros: info.currencyCode == nil ? nil : PurchasePackage.micros(info.price), currencyCode: info.currencyCode,
                period: info.period, introOffer: info.introOffer, introEligible: eligibility[info.productID] ?? false)
        }
        guard !packages.isEmpty else { throw .productNotFound }
        return PurchaseOffering(id: id, packages: packages)
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        if case .playOffer = option { return .failed(.notAllowed) }
        let result: RevenueCatPurchaseResult
        do {
            result = try await client.purchase(offering: package.offering.rawValue, packageID: package.id, option: option)
        } catch {
            return .failed(error)
        }
        switch result {
        case .cancelled:
            return .cancelled
        case .pending:
            return .pending
        case .purchased(let productID, let transactionID):
            let current = await transactions.currentTransactions().filter { $0.productID == productID }
            let match = current.first { transactionID != nil && $0.originalID == transactionID } ?? current.max { $0.purchasedAt < $1.purchasedAt }
            return .purchased(match ?? StoreTransaction(store: .appStore, productID: productID, originalID: transactionID ?? "",
                                                        purchasedAt: now(), environment: .production, signed: ""))
        }
    }

    public func restore() async -> RestoreOutcome {
        let entitlements: [String: RevenueCatEntitlementInfo]
        do {
            entitlements = try await client.restore()
        } catch {
            return .failed(error)
        }
        guard active(entitlements) != nil else { return .nothingToRestore }
        let restored = await transactions.currentTransactions().filter { catalog().owns($0.productID) }
        return .restored(restored)
    }

    public func currentTransactions() async -> [StoreTransaction] {
        await transactions.currentTransactions()
    }

    public func transactionUpdates() -> AsyncStream<StoreTransaction> {
        transactions.transactionUpdates()
    }

    public func finish(_ transaction: StoreTransaction) async {
        await transactions.finish(transaction)
    }

    public func storeEntitlement() async -> StoreEntitlement? {
        guard let info = active(await client.entitlements()) else { return nil }
        return StoreEntitlement(productID: info.productID, expiresAt: info.expiresAt)
    }

    private func active(_ entitlements: [String: RevenueCatEntitlementInfo]) -> RevenueCatEntitlementInfo? {
        guard let id = catalog().entitlement, let info = entitlements[id], info.isActive else { return nil }
        if let expiresAt = info.expiresAt, expiresAt <= now() { return nil }
        return info
    }

    package static func ordered(_ found: [RevenueCatPackageInfo], catalog: [PurchaseCatalogPackage]?) -> [RevenueCatPackageInfo] {
        guard let catalog else { return found }
        return catalog.compactMap { entry in found.first { $0.id == entry.id } }
    }
}

extension StoreKitPurchasing: StoreTransactionReading {}

extension Purchasing {
    #if canImport(StoreKit)
    public static func revenueCat(apiKey: String, appUserID: String? = nil) -> Purchasing {
        Purchasing { context in
            context.catalog().assertPassesEnd(readsPassLengths: false)
            return RevenueCatPurchasing(apiKey: apiKey, appUserID: appUserID ?? context.installID, catalog: context.catalog, now: context.now)
        }
    }
    #endif
}
