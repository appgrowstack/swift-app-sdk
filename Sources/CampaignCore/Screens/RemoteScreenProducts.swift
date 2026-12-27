import Foundation
import PurchasesCore

extension RemoteScreenIntroOffer {
    public init(_ offer: PurchaseIntroOffer) {
        let period: Period = switch offer.period.unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        }
        let mode: PaymentMode = switch offer.paymentMode {
        case .freeTrial: .freeTrial
        case .payUpFront: .payUpFront
        case .payAsYouGo: .payAsYouGo
        }
        self.init(price: offer.price, period: period, periodCount: offer.periodCount, cycles: offer.cycles, paymentMode: mode,
                  renewalPrice: offer.renewalPrice)
    }
}

extension RemoteScreenPassLength {
    public init(_ period: PurchasePeriod) {
        let unit: Unit = switch period.unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        }
        self.init(unit: unit, count: period.value)
    }
}

extension RemoteScreenProduct {
    public init?(package: PurchasePackage, locale: Locale = .current) {
        let period: Period? = switch package.plan {
        case .annual: .year
        case .monthly: .month
        case .weekly: .week
        case .lifetime: .lifetime
        case .pass: .pass
        case .consumable: nil
        }
        guard let period else { return nil }
        let passLength = package.passLength.map(RemoteScreenPassLength.init)
        let payments = package.isCommitment ? package.commitment?.installments ?? 1 : 1
        let amount = package.priceAmountMicros.map { Decimal($0) / 1_000_000 * Decimal(payments) }
        let format = { (value: Decimal) -> String? in
            package.currencyCode.map { value.formatted(.currency(code: $0).locale(locale)) }
        }
        let perMonth = period == .year ? amount.flatMap { format($0 / 12) } : nil
        let perDay = period.days(pass: passLength).flatMap { days in amount.flatMap { format($0 / Decimal(days)) } }
        let commitment = package.commitment.map {
            RemoteScreenCommitment(packageID: $0.packageID, price: $0.price, installments: $0.installments, totalPrice: $0.totalPrice)
        }
        self.init(packageID: package.id, productID: package.productID, price: package.price, pricePerMonth: perMonth, pricePerDay: perDay,
                  priceAmountMicros: package.priceAmountMicros, currencyCode: package.currencyCode, period: period, passLength: passLength,
                  hasIntroOffer: package.introEligible, introOffer: package.introOffer.map(RemoteScreenIntroOffer.init),
                  commitment: commitment)
    }
}

extension RemoteScreenPurchaseResult {
    public init(_ outcome: PurchaseOutcome) {
        self = switch outcome {
        case .purchased: .purchased
        case .cancelled: .cancelled
        case .pending: .pending
        case .failed: .failed
        }
    }
}

extension RemoteScreenRestoreResult {
    public init(_ outcome: RestoreOutcome) {
        self = switch outcome {
        case .restored: .restored
        case .nothingToRestore: .nothing
        case .failed: .failed
        }
    }
}

struct ScreenPurchases: Sendable {
    let purchasing: any StorePurchasing
    let entitlements: EntitlementResolver?

    init(purchasing: any StorePurchasing, entitlements: EntitlementResolver?) {
        self.purchasing = purchasing
        self.entitlements = entitlements
    }

    func packages(_ offering: OfferingID) async -> [PurchasePackage] {
        ((try? await purchasing.offering(offering).packages) ?? []).filter { $0.plan != .consumable }
    }

    func purchase(_ package: PurchasePackage, option asked: PurchaseOption?) async -> PurchaseOutcome {
        let option = Self.option(asked, for: package)
        if let entitlements { return await entitlements.purchase(package, option: option) }
        let outcome = await purchasing.purchase(package, option: option)
        if case .purchased(let transaction) = outcome { await purchasing.finish(transaction) }
        return outcome
    }

    static func option(_ option: PurchaseOption?, for package: PurchasePackage) -> PurchaseOption? {
        switch option {
        case .promotional, .winBack: package.isCommitment ? nil : option
        case .playOffer, nil: option
        }
    }

    func restore() async -> RestoreOutcome {
        if let entitlements { return await entitlements.restore() }
        return await purchasing.restore()
    }
}
