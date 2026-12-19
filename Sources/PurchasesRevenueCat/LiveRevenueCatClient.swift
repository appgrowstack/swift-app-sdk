#if canImport(StoreKit)
import Foundation
import PurchasesCore
import RevenueCat

final class LiveRevenueCatClient: RevenueCatClient, @unchecked Sendable {
    private let lock = NSLock()
    private var packages: [String: [String: Package]] = [:]

    init(apiKey: String, appUserID: String?) {
        if !Purchases.isConfigured {
            Purchases.configure(withAPIKey: apiKey, appUserID: appUserID)
        }
    }

    func offering(_ id: String) async throws(PurchaseFailure) -> [RevenueCatPackageInfo]? {
        let offerings: Offerings
        do {
            offerings = try await Purchases.shared.offerings()
        } catch {
            throw RevenueCatFailures.failure(error)
        }
        guard let offering = offerings.offering(identifier: id) else { return nil }
        lock.withLock { packages[id] = Dictionary(offering.availablePackages.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first }) }
        return offering.availablePackages.map(Self.info)
    }

    func introEligibility(_ productIDs: [String]) async -> [String: Bool] {
        guard !productIDs.isEmpty else { return [:] }
        let found = await Purchases.shared.checkTrialOrIntroDiscountEligibility(productIdentifiers: productIDs)
        return found.mapValues { $0.status == .eligible }
    }

    func purchase(offering: String, packageID: String, option: PurchaseOption?) async throws(PurchaseFailure) -> RevenueCatPurchaseResult {
        var package = lock.withLock { packages[offering]?[packageID] }
        if package == nil {
            _ = try await self.offering(offering)
            package = lock.withLock { packages[offering]?[packageID] }
        }
        guard let package else { throw .productNotFound }
        do {
            let result = try await purchase(package, option: option)
            if result.userCancelled { return .cancelled }
            return .purchased(productID: result.transaction?.productIdentifier ?? package.storeProduct.productIdentifier,
                              transactionID: result.transaction?.transactionIdentifier)
        } catch {
            if let code = error as? ErrorCode, code == .paymentPendingError { return .pending }
            if let code = error as? ErrorCode, code == .purchaseCancelledError { return .cancelled }
            throw RevenueCatFailures.failure(error)
        }
    }

    func restore() async throws(PurchaseFailure) -> [String: RevenueCatEntitlementInfo] {
        do {
            return Self.entitlements(try await Purchases.shared.restorePurchases())
        } catch {
            throw RevenueCatFailures.failure(error)
        }
    }

    func entitlements() async -> [String: RevenueCatEntitlementInfo] {
        guard let info = try? await Purchases.shared.customerInfo() else { return [:] }
        return Self.entitlements(info)
    }

    private func purchase(_ package: Package, option: PurchaseOption?) async throws -> PurchaseResultData {
        switch option {
        case .promotional(let offerID):
            guard let discount = package.storeProduct.discounts.first(where: { $0.offerIdentifier == offerID }) else {
                throw PurchaseFailure.notAllowed
            }
            let offer = try await Purchases.shared.promotionalOffer(forProductDiscount: discount, product: package.storeProduct)
            return try await Purchases.shared.purchase(package: package, promotionalOffer: offer)
        case .winBack(let offerID):
            guard #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) else { throw PurchaseFailure.notAllowed }
            let offers = try await Purchases.shared.eligibleWinBackOffers(forPackage: package)
            guard let offer = offers.first(where: { $0.discount.offerIdentifier == offerID }) else { throw PurchaseFailure.notAllowed }
            return try await Purchases.shared.purchase(PurchaseParams.Builder(package: package).with(winBackOffer: offer).build())
        case .playOffer:
            throw PurchaseFailure.notAllowed
        case nil:
            return try await Purchases.shared.purchase(package: package)
        }
    }

    static func entitlements(_ info: CustomerInfo) -> [String: RevenueCatEntitlementInfo] {
        info.entitlements.all.mapValues {
            RevenueCatEntitlementInfo(isActive: $0.isActive, productID: $0.productIdentifier, expiresAt: $0.expirationDate)
        }
    }

    static func info(_ package: Package) -> RevenueCatPackageInfo {
        let product = package.storeProduct
        let period = product.subscriptionPeriod.map { PurchasePeriod(unit: unit($0.unit), value: $0.value) }
        let intro = product.introductoryDiscount.map { discount in
            PurchaseIntroOffer(
                price: discount.localizedPriceString,
                period: PurchasePeriod(unit: unit(discount.subscriptionPeriod.unit), value: discount.subscriptionPeriod.value),
                periodCount: discount.subscriptionPeriod.value, cycles: discount.numberOfPeriods, paymentMode: paymentMode(discount.paymentMode),
                renewalPrice: product.localizedPriceString)
        }
        return RevenueCatPackageInfo(
            id: package.identifier, productID: product.productIdentifier, plan: plan(package.packageType), displayPrice: product.localizedPriceString,
            price: product.price, currencyCode: product.currencyCode, period: period, introOffer: intro)
    }

    static func plan(_ type: PackageType) -> PurchasePlan? {
        switch type {
        case .annual: .annual
        case .monthly: .monthly
        case .weekly: .weekly
        case .lifetime: .lifetime
        default: nil
        }
    }

    static func unit(_ unit: SubscriptionPeriod.Unit) -> PurchasePeriod.Unit {
        switch unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        @unknown default: .day
        }
    }

    static func paymentMode(_ mode: StoreProductDiscount.PaymentMode) -> PurchaseIntroOffer.PaymentMode {
        switch mode {
        case .freeTrial: .freeTrial
        case .payUpFront: .payUpFront
        default: .payAsYouGo
        }
    }
}
#endif

package enum RevenueCatFailures {
    package static func failure(_ error: any Error) -> PurchaseFailure {
        if let failure = error as? PurchaseFailure { return failure }
        #if canImport(StoreKit)
        if let code = error as? ErrorCode { return failure(code) }
        let nsError = error as NSError
        if nsError.domain == ErrorCode.errorDomain, let code = ErrorCode(rawValue: nsError.code) { return failure(code) }
        #endif
        return .store(code: "unknown")
    }

    #if canImport(StoreKit)
    package static func failure(_ code: ErrorCode) -> PurchaseFailure {
        switch code {
        case .networkError, .offlineConnectionError: .network
        case .purchaseNotAllowedError, .purchaseInvalidError, .ineligibleError: .notAllowed
        case .productNotAvailableForPurchaseError: .productNotFound
        case .productAlreadyPurchasedError: .alreadyOwned
        case .storeProblemError: .storeUnavailable
        case .invalidReceiptError, .missingReceiptFileError, .invalidPromotionalOfferError: .verification
        case .paymentPendingError: .store(code: "payment_pending")
        case .purchaseCancelledError: .store(code: "cancelled")
        default: .store(code: "revenuecat_\(code.rawValue)")
        }
    }
    #endif
}
