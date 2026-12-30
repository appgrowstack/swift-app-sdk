#if canImport(StoreKit)
import Foundation
import PurchasesCore
import StoreKit

final class LiveStoreKitClient: StoreKitClient, @unchecked Sendable {
    private let lock = NSLock()
    private var products: [String: Product] = [:]
    private var unfinished: [String: Transaction] = [:]

    func products(_ ids: Set<String>) async throws(PurchaseFailure) -> [StoreKitProduct] {
        let fetched: [Product]
        do {
            fetched = try await Product.products(for: ids)
        } catch {
            throw StoreKitFailures.failure(error) ?? .storeUnavailable
        }
        lock.withLock { for product in fetched { products[product.id] = product } }
        return fetched.map(Self.product)
    }

    func isEligibleForIntroOffer(productID: String) async -> Bool {
        guard let subscription = lock.withLock({ products[productID] })?.subscription, subscription.introductoryOffer != nil else { return false }
        return await Product.SubscriptionInfo.isEligibleForIntroOffer(for: subscription.subscriptionGroupID)
    }

    func purchase(productID: String, options: StoreKitPurchaseOptions) async throws(PurchaseFailure) -> StoreKitPurchaseResult {
        let product = try await product(productID)
        var set: Set<Product.PurchaseOption> = []
        if let token = options.appAccountToken { set.insert(.appAccountToken(token)) }
        if let promotional = options.promotional {
            set.insert(.promotionalOffer(offerID: promotional.offerID, keyID: promotional.signature.keyID, nonce: promotional.signature.nonce,
                                         signature: promotional.signature.signature, timestamp: promotional.signature.timestamp))
        }
        if let winBack = options.winBackOfferID { set.insert(try Self.winBackOption(product, offerID: winBack)) }
        if options.paysMonthly { set.insert(try Self.monthlyOption(product)) }
        #if os(visionOS)
        throw .storeUnavailable
        #else
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase(options: set)
        } catch {
            guard let failure = StoreKitFailures.failure(error) else { return .userCancelled }
            throw failure
        }
        switch result {
        case .success(let verification):
            return .success(await keep(verification))
        case .userCancelled:
            return .userCancelled
        case .pending:
            return .pending
        @unknown default:
            throw .store(code: "unknown_result")
        }
        #endif
    }

    func sync() async throws(PurchaseFailure) {
        do {
            try await AppStore.sync()
        } catch {
            throw StoreKitFailures.failure(error) ?? .store(code: "cancelled")
        }
    }

    func currentEntitlements() async -> [StoreKitVerified] {
        var out: [StoreKitVerified] = []
        var seen: Set<UInt64> = []
        for await verification in Transaction.currentEntitlements {
            seen.insert(verification.unsafePayloadValue.id)
            out.append(await Self.verified(verification))
        }
        for await verification in Transaction.all {
            let transaction = verification.unsafePayloadValue
            guard transaction.productType == .nonRenewable, transaction.revocationDate == nil, !seen.contains(transaction.id) else { continue }
            out.append(await Self.verified(verification))
        }
        return out
    }

    func unfinished() async -> [StoreKitVerified] {
        var out: [StoreKitVerified] = []
        for await verification in Transaction.unfinished { out.append(await Self.verified(verification)) }
        return out
    }

    func latest(productID: String) async -> StoreKitVerified? {
        guard let verification = await Transaction.latest(for: productID), case .verified(let transaction) = verification else { return nil }
        return .verified(Self.storeTransaction(transaction, graceUntil: nil, signed: verification.jwsRepresentation))
    }

    func accountID() async -> String? {
        guard case .verified(let transaction)? = try? await AppTransaction.shared else { return nil }
        return transaction.appTransactionID
    }

    func finish(_ transaction: StoreTransaction) async {
        if let kept = lock.withLock({ unfinished.removeValue(forKey: transaction.signed) }) { return await kept.finish() }
        for await case .verified(let left) in Transaction.unfinished
        where left.productType == .consumable && left.productID == transaction.productID && String(left.originalID) == transaction.originalID && left.purchaseDate == transaction.purchasedAt {
            await left.finish()
        }
    }

    private func keep(_ verification: VerificationResult<Transaction>) async -> StoreKitVerified {
        if case .verified(let transaction) = verification { lock.withLock { unfinished[verification.jwsRepresentation] = transaction } }
        return await Self.verified(verification)
    }

    func updates() -> AsyncStream<StoreKitVerified> {
        AsyncStream { continuation in
            let task = Task.detached {
                for await verification in Transaction.updates { continuation.yield(await self.keep(verification)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func product(_ id: String) async throws(PurchaseFailure) -> Product {
        if let kept = lock.withLock({ products[id] }) { return kept }
        _ = try await products([id])
        guard let kept = lock.withLock({ products[id] }) else { throw .productNotFound }
        return kept
    }

    private static func winBackOption(_ product: Product, offerID: String) throws(PurchaseFailure) -> Product.PurchaseOption {
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *),
           let offer = product.subscription?.winBackOffers.first(where: { $0.id == offerID }) {
            return .winBackOffer(offer)
        }
        throw .notAllowed
    }

    private static func monthlyOption(_ product: Product) throws(PurchaseFailure) -> Product.PurchaseOption {
        if #available(iOS 26.4, macOS 26.4, tvOS 26.4, watchOS 26.4, visionOS 26.4, *),
           product.subscription?.pricingTerms.contains(where: { $0.billingPlanType == .monthly }) == true {
            return .billingPlanType(.monthly)
        }
        throw .notAllowed
    }

    private static func monthlyPlan(_ product: Product) -> StoreKitMonthlyPlan? {
        guard #available(iOS 26.4, macOS 26.4, tvOS 26.4, watchOS 26.4, visionOS 26.4, *),
              let terms = product.subscription?.pricingTerms.first(where: { $0.billingPlanType == .monthly }) else { return nil }
        return StoreKitMonthlyPlan(displayPrice: terms.billingDisplayPrice, price: terms.billingPrice, billing: period(terms.billingPeriod),
                                   commitment: period(terms.commitmentInfo.period), totalPrice: terms.commitmentInfo.displayPrice)
    }

    private static func period(_ period: Product.SubscriptionPeriod) -> PurchasePeriod {
        PurchasePeriod(unit: StoreKitFailures.unit(period.unit), value: period.value)
    }

    static func verified(_ verification: VerificationResult<Transaction>) async -> StoreKitVerified {
        switch verification {
        case .verified(let transaction):
            .verified(storeTransaction(transaction, graceUntil: await graceUntil(transaction), signed: verification.jwsRepresentation))
        case .unverified(let transaction, _):
            .unverified(storeTransaction(transaction, graceUntil: nil, signed: verification.jwsRepresentation))
        }
    }

    private static func graceUntil(_ transaction: Transaction) async -> Date? {
        guard let end = transaction.expirationDate, end <= Date(), transaction.revocationDate == nil,
              case .verified(let renewal)? = await transaction.subscriptionStatus?.renewalInfo else { return nil }
        return renewal.gracePeriodExpirationDate
    }

    static func storeTransaction(_ transaction: Transaction, graceUntil: Date?, signed: String) -> StoreTransaction {
        StoreTransaction(
            store: .appStore, productID: transaction.productID, originalID: String(transaction.originalID), purchasedAt: transaction.purchaseDate,
            expiresAt: transaction.expirationDate, graceUntil: graceUntil, revokedAt: transaction.revocationDate,
            environment: environment(transaction.environment), signed: signed)
    }

    static func environment(_ environment: AppStore.Environment) -> StoreEnvironment {
        switch environment {
        case .production: .production
        case .xcode: .xcode
        default: .sandbox
        }
    }

    static func product(_ product: Product) -> StoreKitProduct {
        let kind: StoreKitProduct.Kind = switch product.type {
        case .autoRenewable: .autoRenewable
        case .nonRenewable: .nonRenewable
        case .nonConsumable: .nonConsumable
        default: .consumable
        }
        let subscription = product.subscription
        let period = subscription.map { PurchasePeriod(unit: StoreKitFailures.unit($0.subscriptionPeriod.unit), value: $0.subscriptionPeriod.value) }
        let intro = subscription?.introductoryOffer.map { offer in
            PurchaseIntroOffer(
                price: offer.displayPrice, period: PurchasePeriod(unit: StoreKitFailures.unit(offer.period.unit), value: offer.period.value),
                periodCount: offer.period.value, cycles: offer.periodCount, paymentMode: StoreKitFailures.paymentMode(offer.paymentMode),
                renewalPrice: product.displayPrice)
        }
        var read = StoreKitProduct(id: product.id, kind: kind, displayPrice: product.displayPrice, price: product.price,
                                   currencyCode: product.priceFormatStyle.currencyCode, period: period, introOffer: intro,
                                   monthlyPlan: monthlyPlan(product))
        read.displayName = product.displayName
        return read
    }
}

package enum StoreKitFailures {
    package static func failure(_ error: any Error) -> PurchaseFailure? {
        if let failure = error as? PurchaseFailure { return failure }
        if let error = error as? StoreKitError {
            switch error {
            case .userCancelled: return nil
            case .networkError: return .network
            case .notAvailableInStorefront: return .productNotFound
            case .notEntitled: return .notAllowed
            case .systemError: return .storeUnavailable
            case .unknown: return .store(code: "unknown")
            default: return .store(code: "storekit")
            }
        }
        if let error = error as? Product.PurchaseError {
            switch error {
            case .productUnavailable: return .productNotFound
            case .purchaseNotAllowed: return .notAllowed
            case .ineligibleForOffer: return .notAllowed
            case .invalidOfferIdentifier: return .store(code: "invalid_offer_identifier")
            case .invalidOfferPrice: return .store(code: "invalid_offer_price")
            case .invalidOfferSignature: return .store(code: "invalid_offer_signature")
            case .missingOfferParameters: return .store(code: "missing_offer_parameters")
            case .invalidQuantity: return .store(code: "invalid_quantity")
            default: return .store(code: "purchase_error")
            }
        }
        if error is URLError { return .network }
        return .store(code: "unknown")
    }

    static func unit(_ unit: Product.SubscriptionPeriod.Unit) -> PurchasePeriod.Unit {
        switch unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        @unknown default: .day
        }
    }

    static func paymentMode(_ mode: Product.SubscriptionOffer.PaymentMode) -> PurchaseIntroOffer.PaymentMode {
        switch mode {
        case .freeTrial: .freeTrial
        case .payUpFront: .payUpFront
        default: .payAsYouGo
        }
    }
}
#endif
