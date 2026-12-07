import AppEnvironment
import AppGrowStackCore
import CampaignCore
import Foundation
import ScreensAppGrowStack
import ScreensCore
import Testing

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var status = 200
    var body = Data("<html></html>".utf8)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private func stack(_ http: FakeHTTP) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", server: .production, installID: "a1",
                 app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http)
}

private let sha = String(repeating: "c", count: 64)

struct ScreensAppGrowStackTests {
    @Test func fetchesABundleByItsSHA256WithoutAuthorization() async throws {
        let http = FakeHTTP()
        let data = try await AppGrowStackScreenBundleFetcher(stack: stack(http)).fetch(sha256: sha)
        #expect(data == http.body)
        let sent = try #require(http.requests.first)
        #expect(sent.url?.absoluteString == "https://api.appgrowstack.com/v1/screens/bundles/pk_KUdMabcdefghijklmnopqrst/\(sha)")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.3.0/\(ScreensSDK.name)/\(ScreensSDK.version)")
        http.status = 404
        await #expect(throws: AppGrowStackScreenBundleFailure.self) {
            try await AppGrowStackScreenBundleFetcher(stack: stack(http)).fetch(sha256: sha)
        }
    }

    @Test func mapsTheScreenAndThePriceTier() throws {
        let script = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        let screen = CampaignScreen(id: "paywall_a", sha256: sha, kind: "paywall", minHost: "0.1.0", fallback: "app", facts: ["n"],
                                    bytes: 1000, scriptSHA256: script)
        let spec = try #require(AppGrowStackScreenMapping.spec(screen))
        #expect(spec.kind == .paywall && spec.fallback == .app && spec.minHost == ["ios": "0.1.0"] && spec.swipeToClose)
        #expect(spec.scriptSHA256 == script && spec.bytes == 1000)
        #expect(spec.presentation == .full)
        let sheet = CampaignScreen(id: "paywall_b", sha256: sha, kind: "paywall", presentation: "sheet")
        #expect(AppGrowStackScreenMapping.spec(sheet)?.presentation == .sheet)
        #expect(AppGrowStackScreenMapping.spec(CampaignScreen(id: "x", sha256: sha, kind: "popover")) == nil)

        let ladder = AppGrowStackScreenMapping.ladder([CampaignPriceTier(id: "t4800", offering: "tier_4800"),
                                                       CampaignPriceTier(id: "t6000", offering: "no_trial", isDefault: true)])
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "app_transaction", storefront: "JPN")?.offering
            == "tier_4800")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "install_id", storefront: "JPN")?.offering
            == "no_trial")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "app_transaction", storefront: "DEU")?.offering
            == "no_trial")
        #expect(AppGrowStackScreenMapping.campaignValue(.date(Date(timeIntervalSince1970: 2))) == .int(2000))
    }

    @Test func aPresentationCountsEveryStepFromTheTap() {
        let tap = AppGrowStackTap(sinceTapMs: 300, factsMs: 250)
        let fallback = AppGrowStackScreenMapping.presented(
            RemoteScreenPresented(screen: "a", render: .fallback, miss: .keyMismatch, fallbackReason: .notReady, presentAtMs: 1350),
            tap: tap, tappedAtMs: 1000, decidedAtMs: 1320)
        #expect(fallback == CampaignScreenPresented(screen: "a", render: .fallback, miss: .keyMismatch, fallbackReason: .notReady, factsMs: 250,
                                                    registerMs: 300, decideMs: 320, presentMs: 350))
        let shown = AppGrowStackScreenMapping.presented(
            RemoteScreenPresented(screen: "b", render: .opened, miss: .notPrepared, readyAtMs: 1400, presentAtMs: 1410, presentedAtMs: 1900),
            tap: tap, tappedAtMs: 1000, decidedAtMs: 1320)
        #expect(shown == CampaignScreenPresented(screen: "b", render: .opened, miss: .notPrepared, factsMs: 250, registerMs: 300,
                                                 decideMs: 320, readyMs: 400, presentMs: 410, presentedMs: 900))
        #expect(AppGrowStackTap(sinceTapMs: -5, factsMs: -1) == AppGrowStackTap(sinceTapMs: 0, factsMs: 0))
        for render in RemoteScreenRender.allCases { #expect(CampaignScreenPresented.Render(rawValue: render.rawValue) != nil) }
        for miss in RemoteScreenHeldMiss.allCases { #expect(CampaignScreenPresented.Miss(rawValue: miss.rawValue) != nil) }
        for reason in RemoteScreenFallbackReason.allCases {
            #expect(CampaignScreenPresented.FallbackReason(rawValue: reason.rawValue) != nil)
        }
        #expect(RemoteScreenPresented(screen: "a", render: .opened, miss: .none, fallbackReason: .failed).fallbackReason == nil)
    }

    @Test func theScreenKeepsItsCloseSide() throws {
        #expect(AppGrowStackScreenMapping.spec(CampaignScreen(id: "a", sha256: sha, kind: "paywall", close: "start"))?.close == .start)
        #expect(AppGrowStackScreenMapping.spec(CampaignScreen(id: "a", sha256: sha, kind: "paywall", close: "end"))?.close == .end)
        #expect(AppGrowStackScreenMapping.spec(CampaignScreen(id: "a", sha256: sha, kind: "paywall"))?.close == nil)
    }

    @Test func aPlacementWithItsOwnOfferingSellsThatOfferingInsteadOfThePersonsTier() throws {
        let json = """
        {"schema_version":1,"project":"p","version":3,"campaigns":[],"targets":{},
         "screens":{"paywall_a":{"sha256":"\(sha)","kind":"paywall","bytes":1000,"close":"end"}},
         "pricing":{"version":1,"tiers":[{"id":"t4800","offering":"tier_4800"},{"id":"t6000","offering":"no_trial","default":true}]},
         "placement_offerings":{"after_close":"offer_after_close"}}
        """
        guard case .loaded(let set, _) = CampaignSetLoader.load(Data(json.utf8), registry: CampaignRegistry(placements: [], actions: [:], facts: [:], assets: []))
        else { Issue.record("set not loaded"); return }
        let screen = try #require(set.screens["paywall_a"])
        func request(_ placement: String) -> RemoteScreenRequest? {
            AppGrowStackScreenMapping.request(CampaignScreenChoice(campaign: "c1", screen: screen, setVersion: 3, placement: placement), set: set,
                                              facts: [:], personTier: "t4800", assignmentSource: "app_transaction", storefront: "JPN")
        }
        let afterClose = try #require(request("after_close"))
        #expect(afterClose.offering == "offer_after_close")
        #expect(afterClose.priceTier == nil)
        #expect(afterClose.screen.close == .end)
        let locked = try #require(request("locked_feature"))
        #expect(locked.offering == "tier_4800")
        #expect(locked.priceTier == "t4800")
    }

    @MainActor @Test func aPlacementWithoutRemoteScreensIsSkipped() async {
        let s = stack(FakeHTTP())
        let result = await withCheckedContinuation { continuation in
            s.register(placement: "locked_feature") { continuation.resume(returning: $0) }
        }
        #expect(result == .skipped)
    }

    @Test func theStartTimeIsSentAsOneEvent() {
        let s = stack(FakeHTTP())
        let event = s.startEvent
        #expect(event.name == "sdk_start")
        #expect(event.props["sdk"] == .string("appgrowstack"))
        #expect(event.props["ms"] == .int(s.startMs))
        #expect(s.startMs >= 0)
    }
}
