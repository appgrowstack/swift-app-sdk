import Foundation
import PurchasesCore

package struct StoreKitMonthlyPlan: Sendable, Hashable {
    package let displayPrice: String
    package let price: Decimal
    package let installments: Int
    package let totalPrice: String

    package init(displayPrice: String, price: Decimal, installments: Int, totalPrice: String) {
        self.displayPrice = displayPrice
        self.price = price
        self.installments = installments
        self.totalPrice = totalPrice
    }

    package init?(displayPrice: String, price: Decimal, billing: PurchasePeriod, commitment: PurchasePeriod, totalPrice: String) {
        guard let billed = Self.months(billing), let committed = Self.months(commitment), billed == 1, committed == 12 else { return nil }
        self.init(displayPrice: displayPrice, price: price, installments: committed, totalPrice: totalPrice)
    }

    static func months(_ period: PurchasePeriod) -> Int? {
        switch period.unit {
        case .month: period.value
        case .year: period.value * 12
        case .day, .week: nil
        }
    }
}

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
    package let monthlyPlan: StoreKitMonthlyPlan?
    package var displayName = ""

    package init(id: String, kind: Kind, displayPrice: String, price: Decimal, currencyCode: String?, period: PurchasePeriod? = nil,
                 introOffer: PurchaseIntroOffer? = nil, monthlyPlan: StoreKitMonthlyPlan? = nil) {
        self.id = id
        self.kind = kind
        self.displayPrice = displayPrice
        self.price = price
        self.currencyCode = currencyCode
        self.period = period
        self.introOffer = introOffer
        self.monthlyPlan = monthlyPlan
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
    package var paysMonthly: Bool

    package init(appAccountToken: UUID? = nil, promotional: StoreKitPromotional? = nil, winBackOfferID: String? = nil, paysMonthly: Bool = false) {
        self.appAccountToken = appAccountToken
        self.promotional = promotional
        self.winBackOfferID = winBackOfferID
        self.paysMonthly = paysMonthly
    }
}

package protocol StoreKitClient: Sendable {
    func products(_ ids: Set<String>) async throws(PurchaseFailure) -> [StoreKitProduct]
    func isEligibleForIntroOffer(productID: String) async -> Bool
    func purchase(productID: String, options: StoreKitPurchaseOptions) async throws(PurchaseFailure) -> StoreKitPurchaseResult
    func sync() async throws(PurchaseFailure)
    func currentEntitlements() async -> [StoreKitVerified]
    func unfinished() async -> [StoreKitVerified]
    func latest(productID: String) async -> StoreKitVerified?
    func updates() -> AsyncStream<StoreKitVerified>
    func finish(_ transaction: StoreTransaction) async
    func accountID() async -> String?
}

public final class StoreKitPurchasing: StorePurchasing, @unchecked Sendable {
    private let catalog: @Sendable () -> PurchaseCatalog
    private let client: any StoreKitClient
    private let appAccountToken: UUID?
    private let offerSigner: (any PurchaseOfferSigning)?
    private let now: @Sendable () -> Date
    private let gate = PurchaseGate()
    private let introEligibility: IntroEligibility
    private let lock = NSLock()
    private var loaded: [String: StoreKitProduct] = [:]

    #if canImport(StoreKit)
    public convenience init(catalog: @escaping @Sendable () -> PurchaseCatalog, appAccountToken: UUID? = nil, offerSigner: (any PurchaseOfferSigning)? = nil,
                            now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(catalog: catalog, client: LiveStoreKitClient(), appAccountToken: appAccountToken, offerSigner: offerSigner, now: now)
    }
    #endif

    package init(catalog: @escaping @Sendable () -> PurchaseCatalog, client: any StoreKitClient, appAccountToken: UUID? = nil,
                 offerSigner: (any PurchaseOfferSigning)? = nil, introPatience: Duration = .seconds(1), now: @escaping @Sendable () -> Date = { Date() }) {
        self.catalog = catalog
        self.client = client
        self.appAccountToken = appAccountToken
        self.offerSigner = offerSigner
        introEligibility = IntroEligibility(client: client, patience: introPatience)
        self.now = now
    }

    @discardableResult
    public func prefetch() async -> Bool {
        guard let products = try? await load(catalog().iosProducts) else { return false }
        _ = await eligible(products)
        return true
    }

    public func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        let catalog = catalog()
        let entries = (catalog.packages(id) ?? []).filter { $0.ios != nil }
        guard !entries.isEmpty else { throw .productNotFound }
        let products = try await load(Set(entries.compactMap(\.ios)))
        let packages = Self.packages(entries, products: products, eligible: await eligible(products), catalog: catalog, offering: id)
        guard !packages.isEmpty else { throw .productNotFound }
        return PurchaseOffering(id: id, packages: packages)
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        await gate.buy { await self.buy(package, option: option) }
    }

    private func buy(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        if package.isCommitment, option != nil { return .failed(.notAllowed) }
        var options = StoreKitPurchaseOptions(appAccountToken: appAccountToken, paysMonthly: package.isCommitment)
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
            let outcome = Self.outcome(try await client.purchase(productID: package.productID, options: options))
            if case .purchased = outcome { introEligibility.forget() }
            return outcome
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
        introEligibility.forget()
        let owned = await currentTransactions()
        return StoreEntitlement.restores(owned, catalog: catalog(), now: now()) ? .restored(owned) : .nothingToRestore
    }

    public func finish(_ transaction: StoreTransaction) async {
        await client.finish(transaction)
    }

    public func accountID() async -> String? {
        await Self.answer(within: .seconds(2)) { [client] in await client.accountID() }.flatMap { $0.isEmpty ? nil : $0 }
    }

    public func latestTransaction(productID: String) async -> StoreTransaction? {
        await Self.answer(within: .milliseconds(500)) { [client] in await client.latest(productID: productID)?.transaction }
    }

    static func answer<Answer: Sendable>(within timeout: Duration, _ read: @escaping @Sendable () async -> Answer?) async -> Answer? {
        let (answers, continuation) = AsyncStream<Answer?>.makeStream()
        let reading = Task {
            continuation.yield(await read())
            continuation.finish()
        }
        let waiting = Task {
            try? await Task.sleep(for: timeout)
            continuation.finish()
        }
        defer {
            reading.cancel()
            waiting.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }

    public func currentTransactions() async -> [StoreTransaction] {
        await client.currentEntitlements().compactMap(\.transaction)
    }

    public func unfinishedTransactions() async -> [StoreTransaction] {
        await client.unfinished().compactMap(\.transaction)
    }

    public func transactionUpdates() -> AsyncStream<StoreTransaction> {
        let source = client.updates()
        return AsyncStream { continuation in
            let task = Task { [introEligibility] in
                for await item in source {
                    guard let transaction = item.transaction else { continue }
                    introEligibility.forget()
                    continuation.yield(transaction)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func storeEntitlement() async -> StoreEntitlement? {
        StoreEntitlement.strongest(await currentTransactions(), catalog: catalog(), now: now())
    }

    private func load(_ ids: Set<String>) async throws(PurchaseFailure) -> [String: StoreKitProduct] {
        let missing = lock.withLock { ids.subtracting(loaded.keys) }
        if !missing.isEmpty {
            let fetched = try await client.products(missing)
            lock.withLock { for product in fetched { loaded[product.id] = product } }
        }
        return lock.withLock { loaded.filter { ids.contains($0.key) } }
    }

    private func eligible(_ products: [String: StoreKitProduct]) async -> Set<String> {
        await introEligibility.eligible(products.values.filter { $0.introOffer != nil }.map(\.id))
    }

    package static func packages(_ entries: [PurchaseCatalogPackage], products: [String: StoreKitProduct], eligible: Set<String>, catalog: PurchaseCatalog,
                                 offering: OfferingID) -> [PurchasePackage] {
        var committed = false
        return entries.compactMap { entry in
            guard let product = entry.ios.flatMap({ products[$0] }) else { return nil }
            let isCommitment = entry.id == PurchaseCommitment.twelveMonths
            if isCommitment, entries.contains(where: { $0.id != entry.id && $0.ios == entry.ios }) { return nil }
            let commitment = committed || entry.plan != .annual ? nil : product.monthlyPlan.map { plan in
                PurchaseCommitment(packageID: PurchaseCommitment.twelveMonths, price: plan.displayPrice,
                                   priceAmountMicros: product.currencyCode == nil ? nil : PurchasePackage.micros(plan.price),
                                   installments: plan.installments, totalPrice: plan.totalPrice)
            }
            if commitment != nil { committed = true }
            if isCommitment {
                return commitment.map { commitment in
                    var package = PurchasePackage(id: entry.id, offering: offering, productID: product.id, plan: entry.plan, price: commitment.price,
                                                  priceAmountMicros: commitment.priceAmountMicros, currencyCode: product.currencyCode,
                                                  period: PurchasePeriod(unit: .month, value: 1), commitment: commitment)
                    package.displayName = product.displayName
                    return package
                }
            }
            return package(entry, product, introEligible: eligible.contains(product.id), passLength: entry.passLength, commitment: commitment, offering: offering)
        }
    }

    static func package(_ entry: PurchaseCatalogPackage, _ product: StoreKitProduct, introEligible: Bool, passLength: PurchasePeriod?,
                        commitment: PurchaseCommitment?, offering: OfferingID) -> PurchasePackage {
        var package = PurchasePackage(
            id: entry.id, offering: offering, productID: product.id, plan: entry.plan, price: product.displayPrice,
            priceAmountMicros: product.currencyCode == nil ? nil : PurchasePackage.micros(product.price), currencyCode: product.currencyCode,
            period: product.period, passLength: passLength, introOffer: product.introOffer, introEligible: introEligible,
            commitment: commitment)
        package.displayName = product.displayName
        return package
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
            context.catalog().assertPassesEnd(readsPassLengths: true)
            return StoreKitPurchasing(catalog: context.catalog, appAccountToken: context.appAccountToken, offerSigner: context.offerSigner, now: context.now)
        }
    }
    #endif
}
