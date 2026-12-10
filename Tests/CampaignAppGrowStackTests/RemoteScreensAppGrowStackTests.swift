import AppEnvironment
import AppGrowStackCore
import CampaignAppGrowStack
import CampaignCore
import Foundation
import Testing

private let sha = String(repeating: "c", count: 64)

struct RemoteScreensAppGrowStackTests {
    @Test func fetchesABundleByItsSHA256WithoutAuthorization() async throws {
        let http = FakeHTTP([.success((200, "<html></html>", [:])), .success((404, "", [:]))])
        let data = try await AppGrowStackScreenBundleFetcher(stack: stack(http)).fetch(sha256: sha)
        #expect(data == Data("<html></html>".utf8))
        let sent = try #require(http.requests.first)
        #expect(sent.url?.absoluteString == "https://api.appgrowstack.com/v1/screens/bundles/pk_KUdMabcdefghijklmnopqrst/\(sha)")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.3.0/\(CampaignSDK.name)/\(CampaignSDK.version)")
        await #expect(throws: AppGrowStackScreenBundleFailure.self) {
            try await AppGrowStackScreenBundleFetcher(stack: stack(http)).fetch(sha256: sha)
        }
    }

    @MainActor @Test func thePricingReadsThePersonsTierAndRefreshesTheSegments() async {
        let http = FakeHTTP([.success((200, #"{"segments":["power_free"],"price_tier":"t4800"}"#, [:]))])
        let s = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", installID: "a1",
                             app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                             storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http,
                             segmentStore: MemoryAppGrowStackSegmentStore())
        let pricing = s.campaignPricing(assignment: AppGrowStackAssignment(source: "app_transaction", id: "42"), storefront: { "JPN" })
        #expect(pricing.personTier() == nil)
        #expect(pricing.assignmentSource == "app_transaction")
        #expect(await pricing.storefront() == "JPN")
        await pricing.refresh("JPN")
        #expect(pricing.personTier() == "t4800")
        #expect(http.requests.first?.value(forHTTPHeaderField: "AppGrowStack-Assignment") == "app_transaction:42")
        #expect(http.requests.first?.value(forHTTPHeaderField: "AppGrowStack-Storefront") == "JP")
    }

    @Test func theStartTimeIsSentAsOneEvent() {
        let s = stack(FakeHTTP([]))
        let event = s.startEvent
        #expect(event.name == "sdk_start")
        #expect(event.props["sdk"] == .string("appgrowstack"))
        #expect(event.props["ms"] == .int(s.startMs))
        #expect(s.startMs >= 0)
    }
}
