#if canImport(UIKit)
import CampaignCore
import CampaignSwiftUI
import CampaignTesting
import PurchasesCore
import PurchasesTesting
import SwiftUI
import Testing
import UIKit

@MainActor
private final class NoScreens: CampaignScreenPresenting {
    let clock: any RemoteScreenClock = SystemRemoteScreenClock()
    var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var visibleResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var onShown: (@MainActor (RemoteScreenRequest) -> Void)?
    func hold(_ request: RemoteScreenRequest) async {}
    func present(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                 presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> RemoteScreenResult { .closed }
    func dropStale(keeping sha256s: Set<String>) {}
    func prefetch(_ screens: [RemoteScreenSpec]) async {}
}

@MainActor
@Suite(.serialized)
struct MinimalPaywallCloseTests {
    static let set = Data("""
    {"schema_version":1,"project":"example","version":1,"published_at":1765000000000,"policy":{},"targets":{},"campaigns":[],
     "screen_campaigns":[],"screens":{},"entitlement":"premium",
     "offerings":{"default":{"packages":[{"id":"$rc_annual","plan":"annual","ios":"app_annual"},{"id":"$rc_monthly","plan":"monthly","ios":"app_monthly"}]}},
     "legal":{"terms":"https://example.com/terms","privacy":"https://example.com/privacy"},
     "placements":{"settings":{"fallback_gate":"purchase"}}}
    """.utf8)

    let presenter = FakePaywallPresenter()
    let purchasing = FakePurchasing(offerings: [PurchaseOffering(id: "default", packages: [
        PurchasePackage(id: "$rc_annual", offering: "default", productID: "app_annual", plan: .annual, price: "¥19,800",
                        period: PurchasePeriod(unit: .year, value: 1)),
        PurchasePackage(id: "$rc_monthly", offering: "default", productID: "app_monthly", plan: .monthly, price: "¥5,000",
                        period: PurchasePeriod(unit: .month, value: 1)),
    ])])

    func paywall(closable: Bool) async -> Paywall {
        let fetcher = FakeCampaignSetFetcher()
        await fetcher.enqueue(.set(Self.set, etag: "\"v1\""))
        let engine = CampaignEngine(
            fetcher: fetcher, storage: InMemoryCampaignStorage(),
            context: CampaignContext(appVersion: "1.0.0", build: "1", channel: "debug", lang: "ja", region: "JP"),
            person: { "p" }, placements: [], record: { _ in })
        await engine.refresh()
        let paywall = Paywall(runtime: CampaignRuntime(engine: engine, screens: NoScreens()), presenter: presenter, purchasing: purchasing,
                              entitlements: EntitlementResolver(purchasing: purchasing, server: FakeEntitlementServer()), appName: "Trente-Deux")
        if closable { paywall.closableMinimalPlacements = ["settings"] }
        return paywall
    }

    func shown() async throws -> MinimalPaywallModel {
        for _ in 0..<1000 where presenter.minimal == nil { try await Task.sleep(for: .milliseconds(10)) }
        let model = try #require(presenter.minimal)
        await model.load()
        return model
    }

    func window(_ model: MinimalPaywallModel, text: MinimalPaywallText, style: UIUserInterfaceStyle = .light,
                size: UIContentSizeCategory = .large) async throws -> UIWindow {
        AccessibilityTree.turnOn()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: MinimalPaywall(model: model, text: text))
        host.traitOverrides.preferredContentSizeCategory = size
        window.rootViewController = host
        window.makeKeyAndVisible()
        for _ in 0..<20 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        return window
    }

    @Test(arguments: [(MinimalPaywallText.japanese, "閉じる"), (.english, "Close")])
    func theCloseButtonHasANameAndPressingItReturnsClosed(text: MinimalPaywallText, name: String) async throws {
        let paywall = await paywall(closable: true)
        let outcome = Task { await paywall.recommend("settings") }
        let window = try await window(try await shown(), text: text)
        let close = try #require(AccessibilityTree.elements(in: window).first { $0.accessibilityLabel == name })
        #expect(close.accessibilityTraits.contains(.button))
        #expect(close.accessibilityFrame.width >= 44 && close.accessibilityFrame.height >= 44)
        #expect(close.accessibilityActivate())
        #expect(await outcome.value == .closed)
        #expect(presenter.openHandles.isEmpty)
    }

    @Test func withoutThePlacementThereIsNoCloseButton() async throws {
        let paywall = await paywall(closable: false)
        let outcome = Task { await paywall.recommend("settings") }
        let window = try await window(try await shown(), text: .japanese)
        let labels = AccessibilityTree.elements(in: window).compactMap(\.accessibilityLabel)
        #expect(labels.contains("購入を復元"))
        #expect(!labels.contains("閉じる"))
        presenter.end(.restored)
        #expect(await outcome.value == .restored)
    }

    @Test(arguments: [UIUserInterfaceStyle.light, .dark], [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
    func theCloseButtonStaysOnTheScreenAndClearOfTheText(style: UIUserInterfaceStyle, size: UIContentSizeCategory) async throws {
        let paywall = await paywall(closable: true)
        let outcome = Task { await paywall.recommend("settings") }
        let text = MinimalPaywallText.preferred()
        let window = try await window(try await shown(), text: text, style: style, size: size)
        let elements = AccessibilityTree.elements(in: window)
        let close = try #require(elements.first { $0.accessibilityLabel == text.close })
        #expect(window.bounds.contains(close.accessibilityFrame))
        for other in elements where other !== close && other.accessibilityLabel?.isEmpty == false {
            #expect(!other.accessibilityFrame.intersects(close.accessibilityFrame), "\(other.accessibilityLabel ?? "")")
        }
        try save(window, name: "\(text == .japanese ? "ja" : "en")-\(style == .dark ? "dark" : "light")-\(size == .large ? "standard" : "largest")")
        presenter.minimal?.close()
        #expect(await outcome.value == .closed)
    }

    func save(_ window: UIWindow, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["PAYWALL_SNAPSHOT_DIR"] else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
        try #require(image.pngData()).write(to: URL(filePath: directory).appending(path: "minimal-paywall-\(name).png"))
    }
}

@MainActor
enum AccessibilityTree {
    static func turnOn() {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
    }

    static func elements(in root: NSObject) -> [NSObject] {
        if root.isAccessibilityElement { return [root] }
        if let children = root.accessibilityElements as? [NSObject], !children.isEmpty { return children.flatMap(elements) }
        return (root as? UIView)?.subviews.flatMap(elements) ?? []
    }
}
#endif
