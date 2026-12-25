import Foundation
import PurchasesCore
import PurchasesRevenueCat
import PurchasesStoreKit
import Testing
#if canImport(StoreKit)
import RevenueCat
#endif

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private let catalog = PurchaseCatalog(offerings: [
    "default": [
        .init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual"),
        .init(id: "$rc_monthly", plan: .monthly, ios: "app_premium_monthly"),
    ],
    "annual_offer": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual_intro")],
], entitlement: "premium")

private let trial = PurchaseIntroOffer(price: "¥0", period: PurchasePeriod(unit: .week, value: 1), periodCount: 1, cycles: 1,
                                       paymentMode: .freeTrial, renewalPrice: "¥6,000")

private func info(_ id: String, _ product: String, price: Decimal, intro: PurchaseIntroOffer? = nil) -> RevenueCatPackageInfo {
    RevenueCatPackageInfo(id: id, productID: product, plan: nil, displayPrice: "¥\(price)", price: price, currencyCode: "JPY",
                          period: PurchasePeriod(unit: .year, value: 1), introOffer: intro)
}

private func transaction(_ id: String, product: String) -> PurchasesCore.StoreTransaction {
    PurchasesCore.StoreTransaction(store: .appStore, productID: product, originalID: id, purchasedAt: now, expiresAt: now.addingTimeInterval(86_400),
                     environment: .sandbox, signed: "jws.\(id)")
}

private final class FakeClient: RevenueCatClient, @unchecked Sendable {
    var offerings: [String: [RevenueCatPackageInfo]] = [:]
    var current = "default"
    var eligible: [String: Bool] = [:]
    var result: Result<RevenueCatPurchaseResult, PurchaseFailure> = .success(.cancelled)
    var restored: Result<[String: RevenueCatEntitlementInfo], PurchaseFailure> = .success([:])
    var active: [String: RevenueCatEntitlementInfo] = [:]
    var purchased: [(offering: String, package: String, option: PurchaseOption?)] = []
    var askedEligibility: [[String]] = []

    func offering(_ id: String) async throws(PurchaseFailure) -> [RevenueCatPackageInfo]? {
        offerings[id]
    }

    func introEligibility(_ productIDs: [String]) async -> [String: Bool] {
        askedEligibility.append(productIDs)
        return eligible.filter { productIDs.contains($0.key) }
    }

    func purchase(offering: String, packageID: String, option: PurchaseOption?) async throws(PurchaseFailure) -> RevenueCatPurchaseResult {
        purchased.append((offering, packageID, option))
        return try result.get()
    }

    func restore() async throws(PurchaseFailure) -> [String: RevenueCatEntitlementInfo] {
        try restored.get()
    }

    func entitlements() async -> [String: RevenueCatEntitlementInfo] {
        active
    }
}

private final class FakeTransactions: StoreTransactionReading, @unchecked Sendable {
    var transactions: [PurchasesCore.StoreTransaction] = []

    func currentTransactions() async -> [PurchasesCore.StoreTransaction] { transactions }

    func transactionUpdates() -> AsyncStream<PurchasesCore.StoreTransaction> { AsyncStream { $0.finish() } }

    func finish(_ transaction: PurchasesCore.StoreTransaction) async {}
}

private func client() -> FakeClient {
    let client = FakeClient()
    client.offerings = [
        "default": [info("$rc_monthly", "app_premium_monthly", price: 800), info("$rc_annual", "app_premium_annual", price: 6000, intro: trial)],
        "annual_offer": [info("$rc_annual", "app_premium_annual_intro", price: 4800)],
    ]
    client.eligible = ["app_premium_annual": true]
    return client
}

struct RevenueCatPurchasingTests {
    @Test func theNamedOfferingIsReadAndAMissingOneIsNotFoundInsteadOfTheCurrentOne() async throws {
        let fake = client()
        let purchasing = RevenueCatPurchasing(catalog: { catalog }, client: fake, transactions: FakeTransactions())
        let offer = try await purchasing.offering("annual_offer")
        #expect(offer.packages.map(\.productID) == ["app_premium_annual_intro"])
        #expect(offer.packages.allSatisfy { $0.offering == "annual_offer" })
        await #expect(throws: PurchaseFailure.productNotFound) { try await purchasing.offering("winter_sale") }
    }

    @Test func packagesFollowTheCatalogOrderAndCarryTheIntroOfferAndWhetherItCanBeUsed() async throws {
        let fake = client()
        let purchasing = RevenueCatPurchasing(catalog: { catalog }, client: fake, transactions: FakeTransactions())
        let offering = try await purchasing.offering("default")
        #expect(offering.packages.map(\.id) == ["$rc_annual", "$rc_monthly"])
        #expect(offering.packages[0].plan == .annual && offering.packages[0].introOffer == trial && offering.packages[0].introEligible)
        #expect(offering.packages[1].plan == .monthly && !offering.packages[1].introEligible)
        #expect(offering.packages[0].priceAmountMicros == 6_000_000_000)
        #expect(fake.askedEligibility == [["app_premium_annual"]])
    }

    @Test func aPurchaseBuysThePackageOfItsOwnOffering() async throws {
        let fake = client()
        let reader = FakeTransactions()
        let purchasing = RevenueCatPurchasing(catalog: { catalog }, client: fake, transactions: reader, now: { now })
        let package = try await purchasing.offering("annual_offer").packages[0]
        let bought = transaction("1000", product: "app_premium_annual_intro")
        reader.transactions = [transaction("999", product: "app_premium_monthly"), bought]
        fake.result = .success(.purchased(productID: "app_premium_annual_intro", transactionID: "1000"))
        #expect(await purchasing.purchase(package, option: nil) == .purchased(bought))
        #expect(fake.purchased.map(\.offering) == ["annual_offer"])
        #expect(fake.purchased.map(\.package) == ["$rc_annual"])
        fake.result = .success(.cancelled)
        #expect(await purchasing.purchase(package, option: nil) == .cancelled)
        fake.result = .success(.pending)
        #expect(await purchasing.purchase(package, option: nil) == .pending)
        fake.result = .failure(.alreadyOwned)
        #expect(await purchasing.purchase(package, option: nil) == .failed(.alreadyOwned))
        #expect(await purchasing.purchase(package, option: .playOffer(tag: "x")) == .failed(.notAllowed))
    }

    @Test func restoreAndTheStoreAnswerReadTheManifestEntitlement() async {
        let fake = client()
        let reader = FakeTransactions()
        reader.transactions = [transaction("1", product: "app_premium_monthly"), transaction("2", product: "other")]
        let purchasing = RevenueCatPurchasing(catalog: { catalog }, client: fake, transactions: reader, now: { now })
        #expect(await purchasing.restore() == .nothingToRestore)
        fake.restored = .success(["premium": RevenueCatEntitlementInfo(isActive: true, productID: "app_premium_monthly", expiresAt: nil)])
        #expect(await purchasing.restore() == .restored([reader.transactions[0]]))
        fake.restored = .failure(.network)
        #expect(await purchasing.restore() == .failed(.network))
        #expect(await purchasing.storeEntitlement() == nil)
        fake.active = ["pro": RevenueCatEntitlementInfo(isActive: true, productID: "x", expiresAt: nil)]
        #expect(await purchasing.storeEntitlement() == nil)
        fake.active = ["premium": RevenueCatEntitlementInfo(isActive: true, productID: "app_premium_annual", expiresAt: now.addingTimeInterval(60))]
        #expect(await purchasing.storeEntitlement() == StoreEntitlement(productID: "app_premium_annual", expiresAt: now.addingTimeInterval(60)))
    }

    #if canImport(StoreKit)
    @Test func revenueCatErrorsAreReadAsPurchaseFailures() {
        #expect(RevenueCatFailures.failure(ErrorCode.networkError) == .network)
        #expect(RevenueCatFailures.failure(ErrorCode.offlineConnectionError) == .network)
        #expect(RevenueCatFailures.failure(ErrorCode.productAlreadyPurchasedError) == .alreadyOwned)
        #expect(RevenueCatFailures.failure(ErrorCode.purchaseNotAllowedError) == .notAllowed)
        #expect(RevenueCatFailures.failure(ErrorCode.productNotAvailableForPurchaseError) == .productNotFound)
        #expect(RevenueCatFailures.failure(ErrorCode.storeProblemError) == .storeUnavailable)
        #expect(RevenueCatFailures.failure(ErrorCode.invalidReceiptError) == .verification)
        #expect(RevenueCatFailures.failure(ErrorCode.configurationError as any Error) == .store(code: "revenuecat_\(ErrorCode.configurationError.rawValue)"))
    }
    #endif
}
