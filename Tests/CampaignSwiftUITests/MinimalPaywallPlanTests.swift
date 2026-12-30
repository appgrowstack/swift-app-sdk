import Foundation
import PurchasesCore
import Testing
@testable import CampaignSwiftUI

struct MinimalPaywallPlanTests {
    private func intro(_ price: String, _ unit: PurchasePeriod.Unit, _ value: Int, cycles: Int = 1,
                       _ mode: PurchaseIntroOffer.PaymentMode) -> PurchaseIntroOffer {
        PurchaseIntroOffer(price: price, period: PurchasePeriod(unit: unit, value: value), periodCount: value, cycles: cycles, paymentMode: mode,
                           renewalPrice: "¥6,000")
    }

    private func package(_ plan: PurchasePlan, price: String = "¥6,000", name: String? = nil, period: PurchasePeriod? = nil,
                         pass: PurchasePeriod? = nil, intro: PurchaseIntroOffer? = nil, eligible: Bool = true) -> PurchasePackage {
        var package = PurchasePackage(id: "p", offering: "default", productID: "product", plan: plan, price: price, period: period,
                                      passLength: pass, introOffer: intro, introEligible: eligible)
        package.displayName = name
        return package
    }

    private let year = PurchasePeriod(unit: .year, value: 1)

    @Test func aPlanWithoutAnIntroOfferSaysItsNamePricePeriodAndWhatIsPaidToday() {
        let package = package(.annual, name: "プレミアム（年額）", period: year)
        let japanese = MinimalPaywallPlan(package, text: .japanese)
        #expect(japanese.name == "プレミアム（年額）")
        #expect(japanese.price == "¥6,000 / 1年")
        #expect(japanese.details == ["今日のお支払い：¥6,000"])
        #expect(japanese.renews)
        let english = MinimalPaywallPlan(package, text: .english)
        #expect(english.price == "¥6,000 / 1 year")
        #expect(english.details == ["Due today: ¥6,000"])
    }

    @Test func thePeriodComesFromTheProductAndNotFromThePlan() {
        let package = package(.monthly, period: PurchasePeriod(unit: .month, value: 3))
        #expect(MinimalPaywallPlan(package, text: .japanese).price == "¥6,000 / 3か月")
        #expect(MinimalPaywallPlan(package, text: .english).price == "¥6,000 / 3 months")
    }

    @Test func anIntroOfferSaysBothTheFirstPeriodAndThePriceAfterIt() {
        let trial = package(.annual, period: year, intro: intro("¥0", .day, 7, .freeTrial))
        #expect(MinimalPaywallPlan(trial, text: .japanese).details == ["最初の7日は無料、その後は¥6,000 / 1年", "今日のお支払い：¥0"])
        #expect(MinimalPaywallPlan(trial, text: .english).details == ["First 7 days: free. Then ¥6,000 / 1 year.", "Due today: ¥0"])
        let upFront = package(.annual, period: year, intro: intro("¥1,000", .month, 3, .payUpFront))
        #expect(MinimalPaywallPlan(upFront, text: .japanese).details == ["最初の3か月は¥1,000、その後は¥6,000 / 1年", "今日のお支払い：¥1,000"])
        let monthly = package(.annual, period: year, intro: intro("¥300", .month, 1, cycles: 3, .payAsYouGo))
        #expect(MinimalPaywallPlan(monthly, text: .english).details == ["First 3 months: ¥300 / 1 month. Then ¥6,000 / 1 year.", "Due today: ¥300"])
    }

    @Test func anIntroOfferThePersonCannotUseIsNotShown() {
        let used = package(.annual, period: year, intro: intro("¥0", .day, 7, .freeTrial), eligible: false)
        #expect(MinimalPaywallPlan(used, text: .japanese).details == ["今日のお支払い：¥6,000"])
    }

    @Test func aProductBoughtOnceDoesNotRenew() {
        let lifetime = MinimalPaywallPlan(package(.lifetime), text: .japanese)
        #expect(lifetime.name == "買い切り")
        #expect(lifetime.price == "¥6,000")
        #expect(lifetime.details == ["1回だけのお支払い", "今日のお支払い：¥6,000"])
        #expect(!lifetime.renews)
        let pass = MinimalPaywallPlan(package(.pass, pass: PurchasePeriod(unit: .day, value: 30)), text: .english)
        #expect(pass.price == "¥6,000 / 30 days")
        #expect(!pass.renews)
    }

    @Test func twelveMonthlyPaymentsSayTheTotal() throws {
        let annual = PurchasePackage(id: "$rc_annual", offering: "default", productID: "annual", plan: .annual, price: "¥6,000", period: year,
                                     commitment: PurchaseCommitment(packageID: PurchaseCommitment.twelveMonths, price: "¥600", installments: 12,
                                                                    totalPrice: "¥7,200"))
        #expect(MinimalPaywallPlan(annual, text: .japanese).details == ["今日のお支払い：¥6,000"])
        let plan = MinimalPaywallPlan(try #require(annual.committed), text: .japanese)
        #expect(plan.price == "¥600 / 1か月")
        #expect(plan.details == ["12回払い、合計¥7,200", "今日のお支払い：¥600"])
        #expect(plan.renews)
    }

    @Test(arguments: [nil, "", " "]) func aStoreWithoutANameGetsTheNameOfThePlan(_ name: String?) {
        #expect(MinimalPaywallPlan(package(.monthly, name: name), text: .japanese).name == "月額プラン")
        #expect(MinimalPaywallPlan(package(.monthly, name: name), text: .english).price == "¥6,000 / 1 month")
    }
}
