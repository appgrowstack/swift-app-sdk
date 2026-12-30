import Foundation
import PurchasesCore

struct MinimalPaywallPlan {
    let package: PurchasePackage
    let name: String
    let price: String
    let details: [String]
    let renews: Bool

    init(_ package: PurchasePackage, text: MinimalPaywallText) {
        self.package = package
        renews = Self.renews(package)
        let shown = package.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = shown.isEmpty ? text.name(package.plan) : shown
        let period = package.period ?? package.passLength ?? Self.period(package.plan)
        price = text.price(package.price, per: period)
        var details: [String] = []
        var today = package.price
        if package.introEligible, let intro = package.introOffer {
            details.append(text.intro(intro, then: text.price(intro.renewalPrice, per: period)))
            today = intro.price
        }
        if package.isCommitment, let commitment = package.commitment {
            details.append(text.installments.filled(["count": String(commitment.installments), "total": commitment.totalPrice]))
        }
        if !renews { details.append(text.oneTime) }
        details.append(text.dueToday.filled(["price": today]))
        self.details = details
    }

    private static func renews(_ package: PurchasePackage) -> Bool {
        switch package.plan {
        case .annual, .monthly, .weekly: true
        case .lifetime, .pass, .consumable: false
        }
    }

    private static func period(_ plan: PurchasePlan) -> PurchasePeriod? {
        switch plan {
        case .annual: PurchasePeriod(unit: .year, value: 1)
        case .monthly: PurchasePeriod(unit: .month, value: 1)
        case .weekly: PurchasePeriod(unit: .week, value: 1)
        case .lifetime, .pass, .consumable: nil
        }
    }
}

extension MinimalPaywallText {
    func name(_ plan: PurchasePlan) -> String {
        switch plan {
        case .annual: annualPlan
        case .monthly: monthlyPlan
        case .weekly: weeklyPlan
        case .lifetime, .consumable: lifetimePlan
        case .pass: passPlan
        }
    }

    func price(_ price: String, per period: PurchasePeriod?) -> String {
        guard let period else { return price }
        return pricePerPeriod.filled(["price": price, "period": length(period)])
    }

    func intro(_ offer: PurchaseIntroOffer, then price: String) -> String {
        let cycles = max(1, offer.cycles)
        let whole = length(PurchasePeriod(unit: offer.period.unit, value: offer.period.value * cycles))
        switch offer.paymentMode {
        case .freeTrial: return freeIntro.filled(["period": whole, "price": price])
        case .payUpFront: return paidIntro.filled(["period": whole, "intro": offer.price, "price": price])
        case .payAsYouGo:
            return paidIntro.filled(["period": whole, "intro": self.price(offer.price, per: offer.period), "price": price])
        }
    }

    func length(_ period: PurchasePeriod) -> String {
        let (component, unit): (Calendar.Component, NSCalendar.Unit) = switch period.unit {
        case .day: (.day, .day)
        case .week: (.weekOfMonth, .weekOfMonth)
        case .month: (.month, .month)
        case .year: (.year, .year)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        var components = DateComponents()
        components.setValue(period.value, for: component)
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = unit
        return formatter.string(from: components) ?? ""
    }
}

extension String {
    func filled(_ values: [String: String]) -> String {
        values.reduce(self) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }
}
