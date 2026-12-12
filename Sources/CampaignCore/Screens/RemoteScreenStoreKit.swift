#if canImport(StoreKit)
import StoreKit

extension RemoteScreenIntroOffer {
    public init?(storeKit product: Product) {
        guard let offer = product.subscription?.introductoryOffer else { return nil }
        self.init(
            price: offer.displayPrice, period: Self.period(offer.period.unit), periodCount: offer.period.value, cycles: offer.periodCount,
            paymentMode: Self.paymentMode(offer.paymentMode), renewalPrice: product.displayPrice)
    }

    static func period(_ unit: Product.SubscriptionPeriod.Unit) -> Period {
        switch unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        @unknown default: .day
        }
    }

    static func paymentMode(_ mode: Product.SubscriptionOffer.PaymentMode) -> PaymentMode {
        switch mode {
        case .freeTrial: .freeTrial
        case .payUpFront: .payUpFront
        default: .payAsYouGo
        }
    }
}

extension RemoteScreenProduct {
    public static func storeKit(_ product: Product, packageID: String, passLength: RemoteScreenPassLength? = nil) async -> RemoteScreenProduct? {
        guard let period = period(product, passLength: passLength) else { return nil }
        let introOffer = RemoteScreenIntroOffer(storeKit: product)
        let eligible = if introOffer != nil, let subscription = product.subscription { await subscription.isEligibleForIntroOffer } else { false }
        let perMonth = period == .year ? (product.price / 12).formatted(product.priceFormatStyle) : nil
        let perDay = period.days(pass: passLength).map { (product.price / Decimal($0)).formatted(product.priceFormatStyle) }
        return RemoteScreenProduct(
            packageID: packageID, productID: product.id, price: product.displayPrice, pricePerMonth: perMonth, pricePerDay: perDay,
            priceAmountMicros: micros(product.price), currencyCode: product.priceFormatStyle.currencyCode, period: period,
            passLength: passLength, hasIntroOffer: eligible, introOffer: introOffer, commitment: nil)
    }

    static func period(_ product: Product, passLength: RemoteScreenPassLength?) -> Period? {
        if product.type == .nonRenewable { return passLength == nil ? nil : .pass }
        guard let subscription = product.subscription else { return product.type == .nonConsumable ? .lifetime : nil }
        let length = subscription.subscriptionPeriod
        switch (length.unit, length.value) {
        case (.year, 1), (.month, 12): return .year
        case (.month, 1): return .month
        case (.week, 1), (.day, 7): return .week
        default: return nil
        }
    }
}
#endif
