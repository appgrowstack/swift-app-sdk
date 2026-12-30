import Foundation

public struct OfferingID: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }


    public var description: String { rawValue }

    public var isValid: Bool {
        guard let first = rawValue.first, ("a"..."z").contains(first), rawValue.count <= 40 else { return false }
        return rawValue.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }
}

public enum PurchasePlan: String, Sendable, Hashable, Codable, CaseIterable {
    case annual, monthly, weekly, lifetime, pass, consumable

    var needsKnownEnd: Bool { self == .pass || self == .consumable }
}

public struct PurchasePeriod: Sendable, Hashable, Codable {
    public enum Unit: String, Sendable, Hashable, Codable {
        case day, week, month, year
    }

    public let unit: Unit
    public let value: Int

    public init(unit: Unit, value: Int) {
        self.unit = unit
        self.value = value
    }

    public func end(from start: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let component: Calendar.Component = switch unit {
        case .day, .week: .day
        case .month: .month
        case .year: .year
        }
        let count = unit == .week ? value * 7 : value
        return calendar.date(byAdding: component, value: count, to: start) ?? start
    }
}

public struct PurchaseIntroOffer: Sendable, Hashable, Codable {
    public enum PaymentMode: String, Sendable, Hashable, Codable {
        case freeTrial, payAsYouGo, payUpFront
    }

    public let price: String
    public let period: PurchasePeriod
    public let periodCount: Int
    public let cycles: Int
    public let paymentMode: PaymentMode
    public let renewalPrice: String

    public init(price: String, period: PurchasePeriod, periodCount: Int, cycles: Int, paymentMode: PaymentMode, renewalPrice: String) {
        self.price = price
        self.period = period
        self.periodCount = periodCount
        self.cycles = cycles
        self.paymentMode = paymentMode
        self.renewalPrice = renewalPrice
    }
}

public struct PurchaseCommitment: Sendable, Hashable, Codable {
    public static let twelveMonths = "12mo_commitment"

    public let packageID: String
    public let price: String
    public let priceAmountMicros: Int?
    public let installments: Int
    public let totalPrice: String

    public init(packageID: String, price: String, priceAmountMicros: Int? = nil, installments: Int, totalPrice: String) {
        self.packageID = packageID
        self.price = price
        self.priceAmountMicros = priceAmountMicros
        self.installments = installments
        self.totalPrice = totalPrice
    }
}

public struct PurchasePackage: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let offering: OfferingID
    public let productID: String
    public let plan: PurchasePlan
    public let price: String
    public let priceAmountMicros: Int?
    public let currencyCode: String?
    public let period: PurchasePeriod?
    public let passLength: PurchasePeriod?
    public let introOffer: PurchaseIntroOffer?
    public let introEligible: Bool
    public let commitment: PurchaseCommitment?
    public let basePlan: String?
    public var displayName: String? = nil

    public init(id: String, offering: OfferingID, productID: String, plan: PurchasePlan, price: String, priceAmountMicros: Int? = nil,
                currencyCode: String? = nil, period: PurchasePeriod? = nil, passLength: PurchasePeriod? = nil,
                introOffer: PurchaseIntroOffer? = nil, introEligible: Bool = false, commitment: PurchaseCommitment? = nil,
                basePlan: String? = nil) {
        self.id = id
        self.offering = offering
        self.productID = productID
        self.plan = plan
        self.price = price
        self.priceAmountMicros = priceAmountMicros
        self.currencyCode = currencyCode
        self.period = period
        self.passLength = passLength
        self.introOffer = introOffer
        self.introEligible = introOffer != nil && introEligible
        self.commitment = commitment
        self.basePlan = basePlan
    }

    public var isCommitment: Bool {
        id == PurchaseCommitment.twelveMonths || id == commitment?.packageID
    }

    public var committed: PurchasePackage? {
        guard let commitment else { return nil }
        if isCommitment { return self }
        var package = PurchasePackage(id: commitment.packageID, offering: offering, productID: productID, plan: plan, price: commitment.price,
                                      priceAmountMicros: commitment.priceAmountMicros, currencyCode: currencyCode,
                                      period: PurchasePeriod(unit: .month, value: 1), commitment: commitment, basePlan: basePlan)
        package.displayName = displayName
        return package
    }

    public static func micros(_ amount: Decimal) -> Int {
        var scaled = amount * 1_000_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

public struct PurchaseOffering: Sendable, Hashable, Codable, Identifiable {
    public let id: OfferingID
    public let packages: [PurchasePackage]

    public init(id: OfferingID, packages: [PurchasePackage]) {
        self.id = id
        self.packages = packages
    }

    public func package(_ id: String) -> PurchasePackage? {
        packages.package(id)
    }
}

extension Collection<PurchasePackage> {
    public func package(_ id: String) -> PurchasePackage? {
        first { $0.id == id } ?? first { $0.commitment?.packageID == id }?.committed
    }
}

public enum PurchaseOption: Sendable, Hashable {
    case promotional(offerID: String)
    case winBack(offerID: String)
    case playOffer(tag: String)
}

public enum PurchaseFailure: Error, Sendable, Hashable {
    case storeUnavailable
    case productNotFound
    case notAllowed
    case network
    case verification
    case alreadyOwned
    case store(code: String)

    public var code: String {
        switch self {
        case .storeUnavailable: "store_unavailable"
        case .productNotFound: "product_not_found"
        case .notAllowed: "not_allowed"
        case .network: "network"
        case .verification: "verification"
        case .alreadyOwned: "already_owned"
        case .store(let code): code
        }
    }
}

public enum PurchaseOutcome: Sendable, Hashable {
    case purchased(StoreTransaction)
    case cancelled
    case pending
    case failed(PurchaseFailure)
}

public enum RestoreOutcome: Sendable, Hashable {
    case restored([StoreTransaction])
    case nothingToRestore
    case failed(PurchaseFailure)
}

public enum StoreName: String, Sendable, Hashable, Codable {
    case appStore = "app_store", playStore = "play_store"
}

public enum StoreEnvironment: String, Sendable, Hashable, Codable {
    case production, sandbox, xcode
}

public struct StoreTransaction: Sendable, Hashable, Codable {
    public let store: StoreName
    public let productID: String
    public let originalID: String
    public let purchasedAt: Date
    public let expiresAt: Date?
    public let graceUntil: Date?
    public let revokedAt: Date?
    public let environment: StoreEnvironment
    public let signed: String
    public let basePlan: String?

    public init(store: StoreName, productID: String, originalID: String, purchasedAt: Date, expiresAt: Date? = nil, graceUntil: Date? = nil,
                revokedAt: Date? = nil, environment: StoreEnvironment, signed: String, basePlan: String? = nil) {
        self.store = store
        self.productID = productID
        self.originalID = originalID
        self.purchasedAt = purchasedAt
        self.expiresAt = expiresAt
        self.graceUntil = graceUntil
        self.revokedAt = revokedAt
        self.environment = environment
        self.signed = signed
        self.basePlan = basePlan
    }

    public func expiring(at date: Date) -> StoreTransaction {
        StoreTransaction(store: store, productID: productID, originalID: originalID, purchasedAt: purchasedAt, expiresAt: date, graceUntil: graceUntil,
                         revokedAt: revokedAt, environment: environment, signed: signed, basePlan: basePlan)
    }

    public func isActive(at now: Date) -> Bool {
        revokedAt == nil && (expiresAt.map { max($0, graceUntil ?? $0) > now } ?? true)
    }

    var purchaseID: String { [store.rawValue, productID, originalID].joined(separator: ":") }

    var key: String {
        let times = [purchasedAt, expiresAt].map { $0.map { String(Int(($0.timeIntervalSince1970 * 1000).rounded())) } ?? "" }
        return ([purchaseID] + times).joined(separator: ":")
    }
}

public struct StoreEntitlement: Sendable, Hashable, Codable {
    public let productID: String
    public let expiresAt: Date?
    public let graceUntil: Date?
    public let basePlan: String?

    public init(productID: String, expiresAt: Date?, graceUntil: Date? = nil, basePlan: String? = nil) {
        self.productID = productID
        self.expiresAt = expiresAt
        self.graceUntil = graceUntil
        self.basePlan = basePlan
    }

    public static func strongest(_ transactions: [StoreTransaction], catalog: PurchaseCatalog, now: Date) -> StoreEntitlement? {
        let active = catalog.dated(transactions.filter { catalog.owns($0.productID) }).filter { $0.isActive(at: now) }
        let best = active.max { lhs, rhs in
            switch (lhs.expiresAt, rhs.expiresAt) {
            case (nil, _): false
            case (_, nil): true
            case (let l?, let r?): l < r
            }
        }
        return best.map { StoreEntitlement(productID: $0.productID, expiresAt: $0.expiresAt, graceUntil: $0.graceUntil, basePlan: $0.basePlan) }
    }
}

extension StoreEntitlement {
    var end: Date? { expiresAt.map { max($0, graceUntil ?? $0) } }

    package static func restores(_ transactions: [StoreTransaction], catalog: PurchaseCatalog, now: Date) -> Bool {
        transactions.contains { !catalog.owns($0.productID) && $0.isActive(at: now) } || strongest(transactions, catalog: catalog, now: now) != nil
    }
}

public struct PromotionalOfferSignature: Sendable, Hashable {
    public let keyID: String
    public let nonce: UUID
    public let timestamp: Int
    public let signature: Data

    public init(keyID: String, nonce: UUID, timestamp: Int, signature: Data) {
        self.keyID = keyID
        self.nonce = nonce
        self.timestamp = timestamp
        self.signature = signature
    }
}

public protocol PurchaseOfferSigning: Sendable {
    func signature(productID: String, offerID: String, appAccountToken: UUID?) async throws -> PromotionalOfferSignature
}

public protocol StorePurchasing: Sendable {
    func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering
    func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome
    func restore() async -> RestoreOutcome
    func currentTransactions() async -> [StoreTransaction]
    func unfinishedTransactions() async -> [StoreTransaction]
    func latestTransaction(productID: String) async -> StoreTransaction?
    func transactionUpdates() -> AsyncStream<StoreTransaction>
    func finish(_ transaction: StoreTransaction) async
    func storeEntitlement() async -> StoreEntitlement?
    func accountID() async -> String?
}

extension StorePurchasing {
    public func unfinishedTransactions() async -> [StoreTransaction] { [] }
    public func latestTransaction(productID: String) async -> StoreTransaction? { nil }
    public func accountID() async -> String? { nil }
}

public struct PurchasingContext: Sendable {
    public let installID: String
    public let now: @Sendable () -> Date
    public let catalog: @Sendable () -> PurchaseCatalog
    public let offerSigner: (any PurchaseOfferSigning)?

    public init(installID: String, now: @escaping @Sendable () -> Date, catalog: @escaping @Sendable () -> PurchaseCatalog,
                offerSigner: (any PurchaseOfferSigning)? = nil) {
        self.installID = installID
        self.now = now
        self.catalog = catalog
        self.offerSigner = offerSigner
    }

    public var appAccountToken: UUID? {
        UUID(uuidString: installID)
    }
}

public struct Purchasing: Sendable {
    public let make: @Sendable (PurchasingContext) -> any StorePurchasing

    public init(make: @escaping @Sendable (PurchasingContext) -> any StorePurchasing) {
        self.make = make
    }
}
