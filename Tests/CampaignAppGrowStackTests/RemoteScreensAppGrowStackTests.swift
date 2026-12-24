import AppEnvironment
import AppGrowStackCore
@testable import CampaignAppGrowStack
import CampaignCore
import Foundation
import RulesCore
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
        let http = FakeHTTP([.success((200, #"{"unread":["entitlement","offer_windows"],"segments":{"ids":["power_free"],"computed_at":1},"price":{"tier":"t4800","experiment":null},"entitlement":null,"offer_windows":null}"#, [:]))])
        let s = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "a1",
                             assignment: { AppGrowStackAssignment(source: "app_transaction", id: "42") }, storefront: { "JPN" },
                             app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                             storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http,
                             meStore: MemoryAppGrowStackMeStore())
        let pricing = s.campaignPricing
        #expect(pricing.personTier() == nil)
        #expect(await pricing.storefront() == "JPN")
        await pricing.refresh("JPN")
        #expect(pricing.personTier() == "t4800")
        #expect(await pricing.assignmentSource() == "app_transaction")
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

    @Test func missingSigningKeysAreSentAsOneEvent() {
        let event = AppGrowStack.misconfiguredEvent(.signingKeysMissing)
        #expect(event.name == "sdk_misconfigured")
        #expect(event.props == ["sdk": .string("appgrowstack"), "reason": .string("signing_keys_missing")])
    }
}
