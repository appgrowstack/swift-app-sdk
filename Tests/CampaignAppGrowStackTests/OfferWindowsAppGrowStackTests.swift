import AppEnvironment
import AppGrowStackCore
import CampaignAppGrowStack
import CampaignCore
import Foundation
import PurchasesCore
import RulesCore
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let offer = CampaignTimedOffer(id: "annual_first_year", offering: "annual_offer", windowMinutes: 15)
private let packages = [PurchaseCatalogPackage(id: "$rc_annual", plan: .annual, ios: "app_premium_annual")]
private let purchase = StoreTransaction(store: .appStore, productID: "app_premium_annual", originalID: "t1", purchasedAt: start,
                                        environment: .production, signed: "jws")

private func me(windows: String) -> String {
    #"{"unread":[],"segments":{"ids":[],"computed_at":1},"price":{"tier":null,"experiment":null},"entitlement":null,"offer_windows":\#(windows)}"#
}

private func window(_ state: String, usedAt: String = "null") -> String {
    #"{"offer_id":"annual_first_year","started_at":1799999700000,"ends_at":1800000600000,"state":"\#(state)","used_at":\#(usedAt)}"#
}

private func windowStack(_ http: FakeHTTP) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "a1",
                 assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.3.0", build: "330", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http,
                 meStore: MemoryAppGrowStackMeStore(), now: { start })
}

struct OfferWindowsAppGrowStackTests {
    @Test func theWindowsOfAReadMadeByAnotherCallerAreSeenAtOnce() async {
        let http = FakeHTTP([.success((200, me(windows: "[\(window("open"))]"), [:]))])
        let s = windowStack(http)
        let windows = s.offerWindows(store: MemoryOfferWindowStore())
        #expect(windows.all.isEmpty)
        await s.me.refresh()
        #expect(windows.states == ["annual_first_year": .open])
        #expect(http.requests.count == 1)
    }

    @Test func anUnreadPartKeepsTheWindows() async {
        let http = FakeHTTP([.success((200, me(windows: "[\(window("open"))]"), [:])), .success((200, me(windows: "null"), [:]))])
        let s = windowStack(http)
        let windows = s.offerWindows(store: MemoryOfferWindowStore())
        await windows.sync()
        await s.me.refresh(force: true)
        await windows.sync()
        #expect(windows.states == ["annual_first_year": .open])
    }

    @Test func anOldReadDoesNotReopenAUsedWindowOrDropAStartedOne() async {
        let http = FakeHTTP([.success((200, me(windows: "[]"), [:])), .success((200, window("open"), [:])),
                             .success((200, window("used", usedAt: "1800000000000"), [:])), .success((200, me(windows: "[\(window("open"))]"), [:]))])
        let s = windowStack(http)
        let windows = s.offerWindows(store: MemoryOfferWindowStore())
        await windows.sync()
        await windows.start(offer)
        #expect(windows.states == ["annual_first_year": .open])
        await windows.use(offer, packages: packages, transaction: purchase)
        #expect(windows.states == ["annual_first_year": .used])
        await s.me.refresh(force: true)
        #expect(windows.states == ["annual_first_year": .used])
    }

    @Test func clearingRemovesTheWindowsOfTheSavedAnswer() async {
        let http = FakeHTTP([.success((200, me(windows: "[\(window("open"))]"), [:])), .success((204, "", [:]))])
        let s = windowStack(http)
        let windows = s.offerWindows(store: MemoryOfferWindowStore())
        await windows.sync()
        await windows.clearOfferWindows(includingServer: true)
        #expect(windows.all.isEmpty)
        #expect(http.requests.map(\.httpMethod) == ["GET", "DELETE"])
    }
}
