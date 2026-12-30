import CampaignCore
import PurchasesCore
import SwiftUI

public struct MinimalPaywallText: Sendable, Hashable {
    public var close: String
    public var restore: String
    public var terms: String
    public var privacy: String
    public var unavailable: String
    public var purchaseFailed: String
    public var nothingToRestore: String
    public var restoreFailed: String
    public var pending: String
    public var annualPlan: String
    public var monthlyPlan: String
    public var weeklyPlan: String
    public var lifetimePlan: String
    public var passPlan: String
    public var pricePerPeriod: String
    public var freeIntro: String
    public var paidIntro: String
    public var installments: String
    public var oneTime: String
    public var dueToday: String
    public var renewal: String
    public var locale: Locale

    public static let english = MinimalPaywallText(
        close: "Close", restore: "Restore Purchases", terms: "Terms of Use", privacy: "Privacy Policy",
        unavailable: "Plans are not available right now.", purchaseFailed: "The purchase did not go through.",
        nothingToRestore: "There were no purchases to restore.", restoreFailed: "Purchases could not be restored.",
        pending: "The purchase is waiting for approval.",
        annualPlan: "Yearly plan", monthlyPlan: "Monthly plan", weeklyPlan: "Weekly plan", lifetimePlan: "Lifetime", passPlan: "Pass",
        pricePerPeriod: "{price} / {period}", freeIntro: "First {period}: free. Then {price}.", paidIntro: "First {period}: {intro}. Then {price}.",
        installments: "{count} payments, {total} in total.", oneTime: "One-time purchase.", dueToday: "Due today: {price}",
        renewal: "Subscriptions renew automatically until you cancel. To stop the next renewal, cancel at least 24 hours before the current "
            + "period ends: open the Settings app, tap your name, then tap Subscriptions.",
        locale: Locale(identifier: "en"))

    public static let japanese = MinimalPaywallText(
        close: "閉じる", restore: "購入を復元", terms: "利用規約", privacy: "プライバシーポリシー",
        unavailable: "今はプランを読み込めません。", purchaseFailed: "購入できませんでした。",
        nothingToRestore: "復元できる購入がありません。", restoreFailed: "購入を復元できませんでした。",
        pending: "購入は承認を待っています。",
        annualPlan: "年額プラン", monthlyPlan: "月額プラン", weeklyPlan: "週額プラン", lifetimePlan: "買い切り", passPlan: "パス",
        pricePerPeriod: "{price} / {period}", freeIntro: "最初の{period}は無料、その後は{price}", paidIntro: "最初の{period}は{intro}、その後は{price}",
        installments: "{count}回払い、合計{total}", oneTime: "1回だけのお支払い", dueToday: "今日のお支払い：{price}",
        renewal: "サブスクリプションは、解約するまで自動で更新されます。次の更新を止めるには、今の期間が終わる24時間前までに解約してください。"
            + "解約は、「設定」アプリで自分の名前をタップし、「サブスクリプション」を開くとできます。",
        locale: Locale(identifier: "ja"))

    public static func preferred(_ languages: [String] = Locale.preferredLanguages) -> MinimalPaywallText {
        languages.first?.hasPrefix("ja") == true ? .japanese : .english
    }

    func notice(_ notice: MinimalPaywallModel.Notice) -> String {
        switch notice {
        case .purchaseFailed: purchaseFailed
        case .nothingToRestore: nothingToRestore
        case .restoreFailed: restoreFailed
        case .pending: pending
        }
    }
}

public struct MinimalPaywall: View {
    let model: MinimalPaywallModel
    let text: MinimalPaywallText
    @Environment(\.dynamicTypeSize) private var textSize

    public init(model: MinimalPaywallModel, text: MinimalPaywallText = .preferred()) {
        self.model = model
        self.text = text
    }

    public var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("campaign.minimal_paywall")
        .overlay(alignment: .topTrailing) {
            if model.closable { closeButton }
        }
        .accessibilityAction(.escape) { model.close() }
    }

    private var content: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 24)
            Text(model.appName)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            packages
            if plans.contains(where: \.renews) {
                Text(text.renewal)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let notice = model.notice {
                Text(text.notice(notice))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
            Button(text.restore) { Task { await model.restore() } }
                .disabled(model.phase == .purchasing || model.phase == .restoring)
            if let legal = model.legal {
                row {
                    Link(text.terms, destination: legal.terms)
                    Link(text.privacy, destination: legal.privacy)
                }
                .font(.footnote)
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
    }

    private var plans: [MinimalPaywallPlan] {
        model.packages.map { MinimalPaywallPlan($0, text: text) }
    }

    private func row(@ViewBuilder content: () -> some View) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 16))
        return layout { content() }
    }

    private var closeButton: some View {
        Button { model.close() } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(.background.opacity(0.9), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.phase == .purchasing)
        .accessibilityLabel(text.close)
        .accessibilityIdentifier("campaign.minimal_paywall.close")
        .padding(8)
    }

    @ViewBuilder
    private var packages: some View {
        switch model.phase {
        case .loading:
            ProgressView()
        case .empty:
            Text(text.unavailable)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        case .ready, .purchasing, .restoring:
            VStack(spacing: 12) {
                ForEach(plans, id: \.package.id) { plan in
                    VStack(alignment: .leading, spacing: 4) {
                        Button { Task { await model.purchase(plan.package) } } label: {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) {
                                    Text(plan.name)
                                    Spacer(minLength: 0)
                                    Text(plan.price).bold()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(plan.name)
                                    Text(plan.price).bold()
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.5)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.roundedRectangle(radius: 16))
                        .disabled(model.phase != .ready)
                        ForEach(plan.details, id: \.self) { Text($0) }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
