import AppEnvironment
import DebugCore
import DebugSwiftUI
import Foundation
import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
final class PreviewConnection: DebugConnection {
    var reason: AppEnvironment.Reason
    var marks: Set<String>
    var hasSessions = true
    var asksForRefunds = true
    var isInternalDevice = false

    init(reason: AppEnvironment.Reason, marks: Set<String> = []) {
        self.reason = reason
        self.marks = marks
    }

    func refresh() async {}
    func board(_ id: String) async -> [DebugRow] { [DebugRow("install_id", "a1b2c3d4-0000-4000-8000-000000000001")] }
    func export(overrides: DebugOverrides, readsOverrides: Bool) async -> DebugExport {
        DebugExport(exportedAt: Date(timeIntervalSince1970: 0), sdk: "swift-app-sdk/0.26.0", environment: AppEnvironment(reason: reason),
                    appVersion: "1.0", build: "1", installID: "install-1", personID: nil, device: nil, marks: [], segments: [], priceTier: nil,
                    entitlement: .none, set: nil, overrides: overrides, readsOverrides: readsOverrides, offers: [], traces: [], events: [])
    }
    func sandboxPurchaseToRefund() async -> UInt64? { nil }
    func products() -> [String] { ["app_premium_annual", "app_premium_monthly"] }
    func experiments() -> [DebugExperiment] { [DebugExperiment(id: "paywall_layout", variants: ["a", "b"])] }
    func campaigns() -> [DebugCampaign] { [DebugCampaign(id: "trial-2nd", type: "screen", status: "active", placement: "onboarding_end")] }
    func present(campaign: String) async {}
    func placements() async -> [String] { ["onboarding_end"] }
    func screens() async -> [String] { ["paywall_a"] }
    func present(placement: String) async {}
    func present(screen: String, placement: String) async {}
    func explain(placement: String) async -> [DebugRow] { [] }
    func clearOffers(includingServer: Bool) async {}
    func resetSDK(_ id: String) async {}
    func renewInstall() {}
    func apply(_ overrides: DebugOverrides, readsOverrides: Bool, changed: DebugOverrideKind?) {}
    func setInternalDevice(_ on: Bool) { isInternalDevice = on }
    func preview(_ url: URL) -> Bool { true }
    func preview(payload: String) -> Bool { true }
    func claimOwner(_ url: URL) async -> Bool { false }
    func record(_ event: DebugEvent) {}
}

@MainActor
func previewMenu(_ reason: AppEnvironment.Reason, marks: Set<String> = [], japanese: Bool = true) -> DebugMenu {
    let menu = DebugMenu(connection: PreviewConnection(reason: reason, marks: marks),
                         store: MemoryDebugOverrideStore(DebugOverrides(entitlement: DebugEntitlementOverride(kind: .premium, productID: "app_premium_annual"),
                                                                        clockOffset: 259_200)),
                         resets: [DebugReset(id: "onboarding", title: "オンボーディング") {}, DebugReset(id: "records", title: "記録") {}],
                         scenarios: [DebugScenario(id: "offer_step", title: "オファーの段階") { _ in }], text: DebugText(japanese: japanese),
                         deviceNow: { Date(timeIntervalSince1970: 1_800_000_000) }, terminate: {})
    return menu
}

@MainActor
func render(_ view: some View, size: CGSize, name: String) -> Int {
    #if canImport(UIKit)
    let host = UIHostingController(rootView: view)
    let window = UIWindow(frame: CGRect(origin: .zero, size: size))
    window.rootViewController = host
    window.makeKeyAndVisible()
    host.view.frame = window.bounds
    host.view.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let image = UIGraphicsImageRenderer(size: size).image { context in host.view.layer.render(in: context.cgContext) }
    let data = image.pngData() ?? Data()
    #elseif canImport(AppKit)
    let host = NSHostingView(rootView: view.background(Color.white))
    host.appearance = NSAppearance(named: .aqua)
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
    host.cacheDisplay(in: host.bounds, to: rep)
    let data = rep.representation(using: .png, properties: [:]) ?? Data()
    #endif
    if let directory = ProcessInfo.processInfo.environment["DEBUG_SNAPSHOT_DIR"] {
        try? data.write(to: URL(filePath: directory).appending(path: "\(name).png"))
    }
    return data.count
}

@MainActor
struct DebugSwiftUITests {
    @Test func menuRendersForEveryAudience() {
        for (name, reason, marks) in [("development", AppEnvironment.Reason.simulator, Set<String>()),
                                      ("testflight-tester", .testFlight, ["internal_tester"]),
                                      ("store-tester", .appStore, ["internal_tester"])] {
            let menu = previewMenu(reason, marks: marks)
            #expect(render(DebugMenuView(menu: menu), size: CGSize(width: 393, height: 2600), name: "debug-menu-\(name)") > 1000)
        }
        #expect(render(DebugMenuView(menu: previewMenu(.simulator, japanese: false)), size: CGSize(width: 393, height: 2600),
                       name: "debug-menu-development-en") > 1000)
    }

    @Test func theTopOfTheMenuSaysWhatIsChanged() {
        #expect(previewMenu(.simulator).summary == "テスト用に変更中: Premium（app_premium_annual）・日付 +3日")
        #expect(previewMenu(.simulator, japanese: false).summary == "Changed for testing: Premium (app_premium_annual) · Date +3d")
        #expect(previewMenu(.appStore, marks: ["internal_tester"]).summary == "変更なし")
    }
}
