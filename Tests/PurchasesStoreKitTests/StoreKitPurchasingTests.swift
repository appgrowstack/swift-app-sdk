import Foundation
import PurchasesCore
@testable import PurchasesStoreKit
import Testing
#if canImport(StoreKit)
import StoreKit
#endif

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let token = UUID(uuidString: "A1B2C3D4-0000-4000-8000-000000000001")!

private let catalog = PurchaseCatalog(offerings: [
    "default": [
        .init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual"),
        .init(id: "$rc_monthly", plan: .monthly, ios: "app_premium_monthly"),
    ],
    "annual_offer": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual_intro")],
    "gone": [.init(id: "$rc_annual", plan: .annual, ios: "not_in_store")],
])

private let trial = PurchaseIntroOffer(price: "¥0", period: PurchasePeriod(unit: .week, value: 1), periodCount: 1, cycles: 1,
                                       paymentMode: .freeTrial, renewalPrice: "¥6,000")

private func transaction(_ id: String, product: String, expires: Date? = now.addingTimeInterval(86_400), revoked: Date? = nil) -> StoreTransaction {
    StoreTransaction(store: .appStore, productID: product, originalID: id, purchasedAt: now, expiresAt: expires, revokedAt: revoked,
                     environment: .sandbox, signed: "jws.\(id)")
}

private final class FakeClient: StoreKitClient, @unchecked Sendable {
    private let lock = NSLock()
    var products: [StoreKitProduct] = []
    var result: Result<StoreKitPurchaseResult, PurchaseFailure> = .success(.userCancelled)
    var syncFailure: PurchaseFailure?
    var entitlements: [StoreKitVerified] = []
    var asked: [Set<String>] = []
    var purchased: [(String, StoreKitPurchaseOptions)] = []
    var streamed: [StoreKitVerified] = []

    func products(_ ids: Set<String>) async throws(PurchaseFailure) -> [StoreKitProduct] {
        lock.withLock { asked.append(ids) }
        return products.filter { ids.contains($0.id) }
    }

    func purchase(productID: String, options: StoreKitPurchaseOptions) async throws(PurchaseFailure) -> StoreKitPurchaseResult {
        lock.withLock { purchased.append((productID, options)) }
        return try result.get()
    }

    func sync() async throws(PurchaseFailure) {
        if let syncFailure { throw syncFailure }
    }

    func currentEntitlements() async -> [StoreKitVerified] {
        entitlements
    }

    func updates() -> AsyncStream<StoreKitVerified> {
        let items = streamed
        return AsyncStream { continuation in
            items.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

private struct Signer: PurchaseOfferSigning {
    func signature(productID: String, offerID: String, appAccountToken: UUID?) async throws -> PromotionalOfferSignature {
        PromotionalOfferSignature(keyID: "KEY", nonce: token, timestamp: 1_800_000_000_000, signature: Data([1, 2]))
    }
}

private func client() -> FakeClient {
    let client = FakeClient()
    client.products = [
        StoreKitProduct(id: "app_premium_annual", kind: .autoRenewable, displayPrice: "¥6,000", price: 6000, currencyCode: "JPY",
                        period: PurchasePeriod(unit: .year, value: 1), introOffer: trial, introEligible: true),
        StoreKitProduct(id: "app_premium_monthly", kind: .autoRenewable, displayPrice: "¥800", price: 800, currencyCode: "JPY",
                        period: PurchasePeriod(unit: .month, value: 1), introOffer: trial, introEligible: false),
        StoreKitProduct(id: "app_premium_annual_intro", kind: .autoRenewable, displayPrice: "¥4,800", price: 4800, currencyCode: "JPY",
                        period: PurchasePeriod(unit: .year, value: 1)),
    ]
    return client
}

struct StoreKitPurchasingTests {
    @Test func theOfferingKeepsTheCatalogOrderAndCarriesTheIntroOfferAndWhetherItCanBeUsed() async throws {
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: client(), now: { now })
        let offering = try await purchasing.offering("default")
        #expect(offering.id == "default")
        #expect(offering.packages.map(\.id) == ["$rc_annual", "$rc_monthly"])
        let annual = offering.packages[0]
        #expect(annual.offering == "default" && annual.plan == .annual && annual.price == "¥6,000")
        #expect(annual.priceAmountMicros == 6_000_000_000 && annual.currencyCode == "JPY")
        #expect(annual.introOffer == trial && annual.introEligible)
        #expect(offering.packages[1].introOffer == trial && !offering.packages[1].introEligible)
        let offer = try await purchasing.offering("annual_offer")
        #expect(offer.packages.map(\.productID) == ["app_premium_annual_intro"])
    }

    @Test func anUnknownOfferingOrOneWithoutStoreProductsIsNotFound() async {
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: client())
        await #expect(throws: PurchaseFailure.productNotFound) { try await purchasing.offering("missing") }
        await #expect(throws: PurchaseFailure.productNotFound) { try await purchasing.offering("gone") }
    }

    @Test func productsAreLoadedOnce() async throws {
        let fake = client()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake)
        #expect(await purchasing.prefetch())
        _ = try await purchasing.offering("default")
        _ = try await purchasing.offering("annual_offer")
        #expect(fake.asked.count == 1)
        #expect(fake.asked[0] == catalog.iosProducts)
    }

    @Test func aPurchaseCarriesTheInstallTokenAndOnlyAVerifiedTransactionIsPurchased() async throws {
        let fake = client()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake, appAccountToken: token, offerSigner: Signer())
        let package = try await purchasing.offering("default").packages[0]
        let bought = transaction("t1", product: "app_premium_annual")
        fake.result = .success(.success(.verified(bought)))
        #expect(await purchasing.purchase(package, option: nil) == .purchased(bought))
        #expect(fake.purchased[0].1.appAccountToken == token)
        fake.result = .success(.success(.unverified(bought)))
        #expect(await purchasing.purchase(package, option: nil) == .failed(.verification))
        fake.result = .success(.userCancelled)
        #expect(await purchasing.purchase(package, option: nil) == .cancelled)
        fake.result = .success(.pending)
        #expect(await purchasing.purchase(package, option: nil) == .pending)
        fake.result = .failure(.network)
        #expect(await purchasing.purchase(package, option: nil) == .failed(.network))
    }

    @Test func thePurchaseOptionsComeFromTheOption() async throws {
        let fake = client()
        fake.result = .success(.userCancelled)
        let signed = StoreKitPurchasing(catalog: { catalog }, client: fake, appAccountToken: token, offerSigner: Signer())
        let package = try await signed.offering("default").packages[0]
        _ = await signed.purchase(package, option: .promotional(offerID: "annual_first_year"))
        #expect(fake.purchased.last?.1.promotional?.offerID == "annual_first_year")
        #expect(fake.purchased.last?.1.promotional?.signature.keyID == "KEY")
        _ = await signed.purchase(package, option: .winBack(offerID: "come_back"))
        #expect(fake.purchased.last?.1.winBackOfferID == "come_back")
        #expect(await signed.purchase(package, option: .playOffer(tag: "x")) == .failed(.notAllowed))
        let unsigned = StoreKitPurchasing(catalog: { catalog }, client: fake)
        #expect(await unsigned.purchase(package, option: .promotional(offerID: "a")) == .failed(.notAllowed))
    }

    @Test func restoreSyncsAndReturnsTheVerifiedCatalogTransactions() async {
        let fake = client()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake)
        #expect(await purchasing.restore() == .nothingToRestore)
        let kept = transaction("t1", product: "app_premium_monthly")
        fake.entitlements = [.verified(kept), .unverified(transaction("t2", product: "app_premium_annual")),
                             .verified(transaction("t3", product: "other"))]
        #expect(await purchasing.restore() == .restored([kept]))
        fake.syncFailure = .network
        #expect(await purchasing.restore() == .failed(.network))
    }

    @Test func theStoreAnswerUsesOnlyActiveCatalogTransactions() async {
        let fake = client()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake, now: { now })
        fake.entitlements = [
            .verified(transaction("old", product: "app_premium_monthly", expires: now.addingTimeInterval(-1))),
            .verified(transaction("refund", product: "app_premium_annual", revoked: now)),
            .unverified(transaction("bad", product: "app_premium_annual", expires: nil)),
            .verified(transaction("other", product: "other", expires: nil)),
        ]
        #expect(await purchasing.storeEntitlement() == nil)
        fake.entitlements.append(.verified(transaction("ok", product: "app_premium_monthly")))
        #expect(await purchasing.storeEntitlement() == StoreEntitlement(productID: "app_premium_monthly", expiresAt: now.addingTimeInterval(86_400)))
        #expect(await purchasing.currentTransactions().map(\.originalID) == ["old", "refund", "other", "ok"])
    }

    @Test func theTransactionStreamDropsUnverifiedTransactions() async {
        let fake = client()
        fake.streamed = [.unverified(transaction("bad", product: "app_premium_annual")), .verified(transaction("ok", product: "app_premium_annual"))]
        var seen: [String] = []
        for await item in StoreKitPurchasing(catalog: { catalog }, client: fake).transactionUpdates() { seen.append(item.originalID) }
        #expect(seen == ["ok"])
    }

    #if canImport(StoreKit)
    @Test func storeKitErrorsAreReadAsPurchaseFailures() {
        #expect(StoreKitFailures.failure(StoreKitError.userCancelled) == nil)
        #expect(StoreKitFailures.failure(StoreKitError.networkError(URLError(.notConnectedToInternet))) == .network)
        #expect(StoreKitFailures.failure(StoreKitError.notAvailableInStorefront) == .productNotFound)
        #expect(StoreKitFailures.failure(StoreKitError.notEntitled) == .notAllowed)
        #expect(StoreKitFailures.failure(Product.PurchaseError.purchaseNotAllowed) == .notAllowed)
        #expect(StoreKitFailures.failure(Product.PurchaseError.productUnavailable) == .productNotFound)
        #expect(StoreKitFailures.failure(Product.PurchaseError.invalidOfferSignature) == .store(code: "invalid_offer_signature"))
        #expect(StoreKitFailures.failure(URLError(.timedOut)) == .network)
        #expect(StoreKitFailures.failure(PurchaseFailure.alreadyOwned) == .alreadyOwned)
    }
    #endif
}
