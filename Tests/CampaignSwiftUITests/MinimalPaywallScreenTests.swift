#if canImport(UIKit)
import CampaignCore
import PurchasesCore
import PurchasesTesting
import SwiftUI
import Testing
import UIKit
@testable import CampaignSwiftUI

@MainActor
@Suite(.serialized)
struct MinimalPaywallScreenTests {
    enum Shelf: String, CaseIterable, Sendable {
        case trial, intro, lifetime

        func packages(_ japanese: Bool) -> [PurchasePackage] {
            let year = PurchasePeriod(unit: .year, value: 1), month = PurchasePeriod(unit: .month, value: 1)
            func package(_ plan: PurchasePlan, _ name: String, _ price: String, _ period: PurchasePeriod?,
                         _ intro: PurchaseIntroOffer? = nil) -> PurchasePackage {
                var package = PurchasePackage(id: plan.rawValue, offering: "default", productID: plan.rawValue, plan: plan, price: price,
                                              period: period, introOffer: intro, introEligible: intro != nil)
                package.displayName = name
                return package
            }
            let annual = japanese ? "プレミアム（年額）" : "Premium Yearly", monthly = japanese ? "プレミアム（月額）" : "Premium Monthly"
            switch self {
            case .trial:
                let trial = PurchaseIntroOffer(price: "¥0", period: PurchasePeriod(unit: .day, value: 7), periodCount: 7, cycles: 1,
                                               paymentMode: .freeTrial, renewalPrice: "¥6,000")
                return [package(.annual, annual, "¥6,000", year, trial), package(.monthly, monthly, "¥800", month)]
            case .intro:
                let first = PurchaseIntroOffer(price: "¥300", period: month, periodCount: 1, cycles: 3, paymentMode: .payAsYouGo,
                                               renewalPrice: "¥800")
                return [package(.annual, annual, "¥6,000", year), package(.monthly, monthly, "¥800", month, first)]
            case .lifetime:
                return [package(.lifetime, japanese ? "プレミアム（買い切り）" : "Premium Lifetime", "¥12,000", nil)]
            }
        }
    }

    func window(_ shelf: Shelf, japanese: Bool, frame: CGSize, size: UIContentSizeCategory = .large,
                safeArea: SafeAreaRegions = .all) async throws -> UIWindow {
        AccessibilityTree.turnOn()
        let model = MinimalPaywallModel(
            appName: "Trente-Deux",
            legal: CampaignLegal(terms: try #require(URL(string: "https://example.com/terms")),
                                 privacy: try #require(URL(string: "https://example.com/privacy"))),
            purchasing: FakePurchasing(offerings: [PurchaseOffering(id: "default", packages: shelf.packages(japanese))]))
        model.closable = true
        await model.load()
        let window = UIWindow(frame: CGRect(origin: .zero, size: frame))
        window.overrideUserInterfaceStyle = .light
        let host = UIHostingController(rootView: MinimalPaywall(model: model, text: japanese ? .japanese : .english))
        host.traitOverrides.preferredContentSizeCategory = size
        host.safeAreaRegions = safeArea
        window.rootViewController = host
        window.makeKeyAndVisible()
        await settle(window)
        return window
    }

    func settle(_ window: UIWindow) async {
        for _ in 0..<20 {
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func labels(_ window: UIWindow) -> [String] {
        AccessibilityTree.elements(in: window).filter { window.bounds.contains($0.accessibilityFrame) }.compactMap(\.accessibilityLabel)
    }

    func scrollView(_ view: UIView) -> UIScrollView? {
        (view as? UIScrollView) ?? view.subviews.lazy.compactMap(scrollView).first
    }

    func expectEverything(_ shelf: Shelf, _ text: MinimalPaywallText, _ shown: [String]) {
        for package in shelf.packages(text == .japanese) {
            let plan = MinimalPaywallPlan(package, text: text)
            #expect(shown.contains { $0.contains(plan.name) && $0.contains(plan.price) }, "\(plan.price) \(shown)")
            for detail in plan.details { #expect(shown.contains(detail), "\(detail) \(shown)") }
        }
        for name in [text.restore, text.terms, text.privacy] { #expect(shown.contains(name), "\(name) \(shown)") }
        #expect(shown.contains(text.renewal) == (shelf != .lifetime))
    }

    @Test(arguments: Shelf.allCases, [true, false])
    func everythingIsOnTheSmallestScreen(_ shelf: Shelf, _ japanese: Bool) async throws {
        let text: MinimalPaywallText = japanese ? .japanese : .english
        let window = try await window(shelf, japanese: japanese, frame: CGSize(width: 375, height: 667))
        try save(window, name: "\(shelf.rawValue)-\(japanese ? "ja" : "en")-375x667")
        expectEverything(shelf, text, labels(window))
    }

    @Test(arguments: [(CGSize(width: 320, height: 568), UIContentSizeCategory.extraExtraExtraLarge),
                      (CGSize(width: 375, height: 667), .accessibilityExtraExtraExtraLarge)], [true, false])
    func whatDoesNotFitCanBeScrolledTo(_ screen: (CGSize, UIContentSizeCategory), _ japanese: Bool) async throws {
        let text: MinimalPaywallText = japanese ? .japanese : .english
        let window = try await window(.trial, japanese: japanese, frame: screen.0, size: screen.1)
        try save(window, name: "large-text-\(japanese ? "ja" : "en")-\(Int(screen.0.width))-top")
        let scroll = try #require(scrollView(window))
        #expect(scroll.contentSize.height > scroll.bounds.height)
        #expect(scroll.contentSize.width <= scroll.bounds.width)
        scroll.contentOffset.y = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        await settle(window)
        try save(window, name: "large-text-\(japanese ? "ja" : "en")-\(Int(screen.0.width))-bottom")
        let whole = try await self.window(.trial, japanese: japanese,
                                          frame: CGSize(width: screen.0.width, height: scroll.contentSize.height.rounded(.up)),
                                          size: screen.1, safeArea: [])
        #expect(scrollView(whole) == nil)
        expectEverything(.trial, text, labels(whole))
    }

    func save(_ window: UIWindow, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["PAYWALL_SNAPSHOT_DIR"] else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
        try #require(image.pngData()).write(to: URL(filePath: directory).appending(path: "minimal-paywall-\(name).png"))
    }
}
#endif
