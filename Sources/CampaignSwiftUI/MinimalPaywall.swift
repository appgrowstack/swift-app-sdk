import CampaignCore
import PurchasesCore
import SwiftUI

public struct MinimalPaywallText: Sendable, Hashable {
    public var restore: String
    public var terms: String
    public var privacy: String
    public var unavailable: String
    public var purchaseFailed: String
    public var nothingToRestore: String
    public var restoreFailed: String
    public var pending: String

    public static let english = MinimalPaywallText(
        restore: "Restore Purchases", terms: "Terms of Use", privacy: "Privacy Policy",
        unavailable: "Plans are not available right now.", purchaseFailed: "The purchase did not go through.",
        nothingToRestore: "There were no purchases to restore.", restoreFailed: "Purchases could not be restored.",
        pending: "The purchase is waiting for approval.")

    public static let japanese = MinimalPaywallText(
        restore: "購入を復元", terms: "利用規約", privacy: "プライバシーポリシー",
        unavailable: "今はプランを読み込めません。", purchaseFailed: "購入できませんでした。",
        nothingToRestore: "復元できる購入がありません。", restoreFailed: "購入を復元できませんでした。",
        pending: "購入は承認を待っています。")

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

    public init(model: MinimalPaywallModel, text: MinimalPaywallText = .preferred()) {
        self.model = model
        self.text = text
    }

    public var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 32)
            Text(model.appName)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            packages
            if let notice = model.notice {
                Text(text.notice(notice))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer(minLength: 16)
            Button(text.restore) { Task { await model.restore() } }
                .disabled(model.phase == .purchasing || model.phase == .restoring)
            if let legal = model.legal {
                HStack(spacing: 16) {
                    Link(text.terms, destination: legal.terms)
                    Link(text.privacy, destination: legal.privacy)
                }
                .font(.footnote)
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("campaign.minimal_paywall")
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
                ForEach(model.packages, id: \.id) { package in
                    Button { Task { await model.purchase(package) } } label: {
                        HStack {
                            Text(MinimalPaywall.title(package))
                            Spacer()
                            Text(package.price).bold()
                        }
                        .padding()
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.phase != .ready)
                }
            }
        }
    }

    static func title(_ package: PurchasePackage) -> String {
        guard let period = package.period ?? package.passLength else { return package.plan.rawValue.capitalized }
        let unit: Calendar.Component = switch period.unit {
        case .day: .day
        case .week: .weekOfMonth
        case .month: .month
        case .year: .year
        }
        var components = DateComponents()
        components.setValue(period.value, for: unit)
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .weekOfMonth, .month, .year]
        return formatter.string(from: components) ?? package.plan.rawValue.capitalized
    }
}
