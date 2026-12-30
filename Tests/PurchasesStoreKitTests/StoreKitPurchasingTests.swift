import Foundation
import PurchasesCore
@testable import PurchasesStoreKit
import PurchasesTesting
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

struct StoreKitLatestTransactionTests {
    @Test func theLatestTransactionTellsARefundAndOnlyAVerifiedOneIsBelieved() async {
        let client = FakeClient()
        let refunded = transaction("t1", product: "app_premium_annual", revoked: now)
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: client)
        #expect(await purchasing.latestTransaction(productID: "app_premium_annual") == nil)
        client.latest = ["app_premium_annual": .verified(refunded)]
        #expect(await purchasing.latestTransaction(productID: "app_premium_annual") == refunded)
        client.latest = ["app_premium_annual": .unverified(refunded)]
        #expect(await purchasing.latestTransaction(productID: "app_premium_annual") == nil)
    }
}

struct StoreKitAccountTests {
    @Test(arguments: [("account", "account"), ("", nil), (nil, nil)] as [(String?, String?)]) func theAccountIsReadFromTheStore(_ read: String?, _ expected: String?) async {
        let client = FakeClient()
        client.account = read
        #expect(await StoreKitPurchasing(catalog: { .empty }, client: client).accountID() == expected)
    }

    @Test(.timeLimit(.minutes(1))) func aStoreThatDoesNotAnswerIsNotWaitedFor() async {
        let never = AsyncStream<Void>.makeStream()
        let answer = await StoreKitPurchasing.answer(within: .milliseconds(10)) {
            await Task { for await _ in never.stream {} }.value
            return "late"
        }
        #expect(answer == nil)
        never.continuation.finish()
    }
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
    var onPurchase: () -> Void = {}
    var record = StoreRecord()
    var finished: [StoreTransaction] = []
    var account: String?
    var latest: [String: StoreKitVerified] = [:]

    func products(_ ids: Set<String>) async throws(PurchaseFailure) -> [StoreKitProduct] {
        lock.withLock { asked.append(ids) }
        return products.filter { ids.contains($0.id) }
    }

    var intro: @Sendable (String, Int) async -> Bool = { id, _ in id == "app_premium_annual" }
    var introAsked: [String] = []

    func isEligibleForIntroOffer(productID: String) async -> Bool {
        let turn = lock.withLock {
            introAsked.append(productID)
            return introAsked.count
        }
        return await intro(productID, turn)
    }

    func purchase(productID: String, options: StoreKitPurchaseOptions) async throws(PurchaseFailure) -> StoreKitPurchaseResult {
        lock.withLock { purchased.append((productID, options)) }
        record.add(.opened(productID: productID))
        await record.readyToAnswer()
        onPurchase()
        return try result.get()
    }

    func sync() async throws(PurchaseFailure) {
        if let syncFailure { throw syncFailure }
    }

    func currentEntitlements() async -> [StoreKitVerified] {
        entitlements
    }

    var left: [StoreKitVerified] = []

    func unfinished() async -> [StoreKitVerified] { left }

    func updates() -> AsyncStream<StoreKitVerified> {
        let items = streamed
        return AsyncStream { continuation in
            items.forEach { continuation.yield($0) }
            if !items.isEmpty { continuation.finish() }
            record.onDelivery { continuation.yield(.verified($0)) }
        }
    }

    func accountID() async -> String? { account }

    func latest(productID: String) async -> StoreKitVerified? { latest[productID] }

    func finish(_ transaction: StoreTransaction) async {
        lock.withLock { finished.append(transaction) }
        record.add(.settled(originalID: transaction.originalID))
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
                        period: PurchasePeriod(unit: .year, value: 1), introOffer: trial),
        StoreKitProduct(id: "app_premium_monthly", kind: .autoRenewable, displayPrice: "¥800", price: 800, currencyCode: "JPY",
                        period: PurchasePeriod(unit: .month, value: 1), introOffer: trial),
        StoreKitProduct(id: "app_premium_annual_intro", kind: .autoRenewable, displayPrice: "¥4,800", price: 4800, currencyCode: "JPY",
                        period: PurchasePeriod(unit: .year, value: 1)),
    ]
    return client
}

private final class Door: Sendable {
    private let (stream, continuation) = AsyncStream<Void>.makeStream()

    func open() { continuation.finish() }

    func passed() async { for await _ in stream {} }
}

@Suite(.timeLimit(.minutes(1))) struct StoreKitIntroEligibilityTests {
    private static let firstYear = PurchaseCatalog(offerings: ["first_year": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual")]])

    private func store(_ fake: FakeClient, patience: Duration = .seconds(60)) -> StoreKitPurchasing {
        StoreKitPurchasing(catalog: { Self.firstYear }, client: fake, introPatience: patience, now: { now })
    }

    private func isEligible(_ store: StoreKitPurchasing) async throws -> Bool {
        try #require(try await store.offering("first_year").packages.first).introEligible
    }

    @Test func aNoIsAskedAgainAndAYesIsKept() async throws {
        let fake = client()
        fake.intro = { _, turn in turn == 2 }
        let store = store(fake)
        #expect(await store.prefetch())
        #expect(try await isEligible(store))
        #expect(try await isEligible(store))
        #expect(fake.introAsked.count == 2 && fake.asked.count == 1)
    }

    @Test func readsAtTheSameTimeWaitForOneSlowAnswer() async throws {
        let (fake, asked, answered) = (client(), Door(), Door())
        fake.intro = { _, turn in
            asked.open()
            await answered.passed()
            return turn == 1
        }
        let store = store(fake, patience: .zero)
        async let first = isEligible(store)
        await asked.passed()
        async let second = isEligible(store)
        for _ in 0..<100 { await Task.yield() }
        answered.open()
        #expect(try await [first, second] == [true, true])
        #expect(fake.introAsked.count == 1)
    }

    @Test func aSlowSecondAnswerDoesNotHoldTheOfferingAndIsUsedWhenItArrives() async throws {
        let (fake, answered) = (client(), Door())
        fake.intro = { _, turn in
            if turn == 1 { return false }
            await answered.passed()
            return true
        }
        let store = store(fake, patience: .milliseconds(10))
        #expect(try await isEligible(store) == false)
        #expect(try await isEligible(store) == false)
        #expect(try await isEligible(store) == false)
        answered.open()
        while try await !isEligible(store) { await Task.yield() }
        #expect(fake.introAsked.count == 2)
    }

    @Test func aPurchaseARestoreAndATransactionAskAgainAfterAYes() async throws {
        let bought = transaction("t1", product: "app_premium_annual")
        let changes: [@Sendable (StoreKitPurchasing) async throws -> Void] = [
            { store in _ = await store.purchase(try await store.offering("first_year").packages[0], option: nil) },
            { store in _ = await store.restore() },
            { store in for await _ in store.transactionUpdates() { break } },
        ]
        for change in changes {
            let fake = client()
            fake.intro = { _, turn in turn == 1 }
            fake.result = .success(.success(.verified(bought)))
            fake.streamed = [.verified(bought)]
            let store = store(fake)
            #expect(try await isEligible(store))
            try await change(store)
            #expect(try await isEligible(store) == false)
        }
    }

    @Test func aSlowAnswerAfterARestoreDoesNotHoldTheOffering() async throws {
        let (fake, never) = (client(), Door())
        fake.intro = { _, turn in
            if turn > 1 { await never.passed() }
            return true
        }
        let store = store(fake, patience: .milliseconds(10))
        #expect(try await isEligible(store))
        _ = await store.restore()
        #expect(try await isEligible(store) == false)
        never.open()
    }

    @Test func anAnswerAskedBeforeAPurchaseIsNotKept() async throws {
        let (fake, asked, answered) = (client(), Door(), Door())
        fake.intro = { _, turn in
            guard turn == 1 else { return false }
            asked.open()
            await answered.passed()
            return true
        }
        fake.result = .success(.success(.verified(transaction("t1", product: "app_premium_annual"))))
        let store = store(fake)
        async let before = isEligible(store)
        await asked.passed()
        let package = PurchasePackage(id: "$rc_annual", offering: "first_year", productID: "app_premium_annual", plan: .annual, price: "¥6,000")
        _ = await store.purchase(package, option: nil)
        answered.open()
        _ = try await before
        #expect(try await isEligible(store) == false)
    }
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

    @Test func aPackageCarriesTheNameFromTheStoreAlsoWhenItIsPaidMonthly() async throws {
        let fake = withMonthlyPlan()
        fake.products[0].displayName = "Premium Yearly"
        let annual = try #require(try await StoreKitPurchasing(catalog: { catalog }, client: fake, now: { now }).offering("default").packages.first)
        #expect(annual.displayName == "Premium Yearly")
        #expect(annual.committed?.displayName == "Premium Yearly")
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

    @Test func restoreSyncsAndReturnsEveryVerifiedTransaction() async {
        let fake = client()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake, now: { now })
        #expect(await purchasing.restore() == .nothingToRestore)
        let kept = transaction("t1", product: "app_premium_monthly")
        let retired = transaction("t3", product: "other")
        fake.entitlements = [.verified(kept), .unverified(transaction("t2", product: "app_premium_annual")), .verified(retired)]
        #expect(await purchasing.restore() == .restored([kept, retired]))
        fake.entitlements = [.verified(retired)]
        #expect(await purchasing.restore() == .restored([retired]))
        fake.syncFailure = .network
        #expect(await purchasing.restore() == .failed(.network))
    }

    @Test func onlyVerifiedUnfinishedTransactionsAreReturned() async {
        let fake = client()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake, now: { now })
        let seat = transaction("t1", product: "seat")
        fake.left = [.verified(seat), .unverified(transaction("t2", product: "seat"))]
        #expect(await purchasing.unfinishedTransactions() == [seat])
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

    private let yearly = StoreKitMonthlyPlan(displayPrice: "¥500", price: 500, installments: 12, totalPrice: "¥6,000")

    private func withMonthlyPlan() -> FakeClient {
        let fake = client()
        fake.products[0] = StoreKitProduct(id: "app_premium_annual", kind: .autoRenewable, displayPrice: "¥6,000", price: 6000, currencyCode: "JPY",
                                           period: PurchasePeriod(unit: .year, value: 1), introOffer: trial, monthlyPlan: yearly)
        return fake
    }

    @Test func theAnnualPackageCarriesTheTwelveMonthPlanAndItIsBoughtWithMonthlyBilling() async throws {
        let fake = withMonthlyPlan()
        let purchasing = StoreKitPurchasing(catalog: { catalog }, client: fake, appAccountToken: token, offerSigner: Signer())
        let offering = try await purchasing.offering("default")
        #expect(offering.packages.map(\.id) == ["$rc_annual", "$rc_monthly"])
        #expect(offering.packages[0].commitment == PurchaseCommitment(packageID: "12mo_commitment", price: "¥500", priceAmountMicros: 500_000_000,
                                                                     installments: 12, totalPrice: "¥6,000"))
        #expect(offering.packages[1].commitment == nil)
        let package = try #require(offering.package("12mo_commitment"))
        #expect(package.price == "¥500" && package.productID == "app_premium_annual" && package.introOffer == nil && package.isCommitment)
        _ = await purchasing.purchase(package, option: nil)
        #expect(fake.purchased.last?.0 == "app_premium_annual" && fake.purchased.last?.1.paysMonthly == true)
        _ = await purchasing.purchase(offering.packages[0], option: nil)
        #expect(fake.purchased.last?.1.paysMonthly == false)
        #expect(await purchasing.purchase(package, option: .promotional(offerID: "a")) == .failed(.notAllowed))
        #expect(fake.purchased.count == 2)
    }

    @Test func withoutTheMonthlyPlanTheCommitmentIsNeverSoldAsThePlainAnnualPackage() async throws {
        let entry = PurchaseCatalogPackage(id: "12mo_commitment", plan: .annual, ios: "app_premium_annual")
        let listed = PurchaseCatalog(offerings: ["default": [.init(id: "$rc_annual", plan: .annual, ios: "app_premium_annual"), entry], "plan": [entry]])
        let plain = StoreKitPurchasing(catalog: { listed }, client: client())
        #expect(try await plain.offering("default").packages.map(\.id) == ["$rc_annual"])
        #expect(try await plain.offering("default").package("12mo_commitment") == nil)
        await #expect(throws: PurchaseFailure.productNotFound) { try await plain.offering("plan") }
        let monthly = StoreKitPurchasing(catalog: { listed }, client: withMonthlyPlan())
        #expect(try await monthly.offering("default").packages.map(\.id) == ["$rc_annual"])
        let alone = try await monthly.offering("plan").packages
        #expect(alone.map(\.id) == ["12mo_commitment"] && alone[0].price == "¥500")
    }

    @Test func onlyMonthlyBillingForTwelveMonthsIsRead() {
        func plan(_ billing: PurchasePeriod, _ commitment: PurchasePeriod) -> StoreKitMonthlyPlan? {
            StoreKitMonthlyPlan(displayPrice: "¥500", price: 500, billing: billing, commitment: commitment, totalPrice: "¥6,000")
        }
        #expect(plan(.init(unit: .month, value: 1), .init(unit: .year, value: 1)) == yearly)
        #expect(plan(.init(unit: .month, value: 1), .init(unit: .month, value: 12)) == yearly)
        #expect(plan(.init(unit: .year, value: 1), .init(unit: .year, value: 1)) == nil)
        #expect(plan(.init(unit: .month, value: 1), .init(unit: .month, value: 6)) == nil)
    }

    @Test func itBehavesLikeEveryStore() async {
        let conformance = StorePurchasingConformance(store: .appStore) { script in
            let fake = FakeClient()
            fake.record = script.record
            fake.products = script.products.map {
                StoreKitProduct(id: $0.productID, kind: $0.plan == .pass ? .nonRenewable : .autoRenewable, displayPrice: $0.price,
                                price: Decimal($0.amount), currencyCode: $0.currencyCode)
            }
            fake.entitlements = script.owned.map(StoreKitVerified.verified)
            switch script.answer {
            case .buys(let bought):
                fake.result = .success(.success(.verified(bought)))
                fake.onPurchase = {
                    let isOwned = fake.entitlements.contains { $0.transaction?.productID == bought.productID }
                    if !isOwned { script.record.add(.charged(productID: bought.productID)) }
                    fake.entitlements.append(.verified(bought))
                }
            case .cancels: fake.result = .success(.userCancelled)
            case .waits: fake.result = .success(.pending)
            case .fails(let failure): fake.result = .failure(failure)
            }
            let current = script.catalog
            return StoreKitPurchasing(catalog: { current }, client: fake, now: { script.now })
        }
        #expect(await conformance.violations() == [])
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
