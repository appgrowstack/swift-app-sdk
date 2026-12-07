import AppGrowStackCore
import Foundation
import Testing

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

private func segmentStack(http: FakeHTTP, store: MemoryAppGrowStackSegmentStore, clock: TestClock) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", installID: "i1", app: app, storage: MemoryAppGrowStackStorage(),
                 deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, segmentStore: store,
                 now: { clock.now })
}

struct AppGrowStackSegmentsTests {
    @Test func withoutAssignmentOrStorefrontNeitherHeaderIsSent() async throws {
        let http = FakeHTTP()
        http.answer = (200, #"{"segments":[]}"#)
        let s = segmentStack(http: http, store: MemoryAppGrowStackSegmentStore(), clock: TestClock(Date(timeIntervalSince1970: 0)))
        #expect(await s.refreshSegments(storefront: "ZZZ"))
        let sent = try #require(http.requests.first)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Assignment") == nil)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Storefront") == nil)
    }

    @Test func storefrontsAreSentAsTwoLetters() {
        #expect(AppGrowStackStorefront.alpha2("DEU") == "DE")
        #expect(AppGrowStackStorefront.alpha2("gbr") == "GB")
        #expect(AppGrowStackStorefront.alpha2("us") == "US")
        #expect(AppGrowStackStorefront.alpha2("XKS") == "XK")
        #expect(AppGrowStackStorefront.alpha2("") == nil)
    }

    @Test func fetchesAndSavesTheSegments() async throws {
        let http = FakeHTTP()
        http.answer = (200, #"{"segments":["power_free",{"id":"interview_2026_12"}],"price_tier":"t4800","computed_at":"2026-12-05T03:00:00Z"}"#)
        let store = MemoryAppGrowStackSegmentStore()
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let s = segmentStack(http: http, store: store, clock: clock)
        #expect(s.segments.isEmpty)
        #expect(await s.refreshSegments(assignment: AppGrowStackAssignment(source: "app_transaction", id: "tx_1"), storefront: "JPN"))
        #expect(s.segments == ["power_free", "interview_2026_12"])
        #expect(s.priceTier == "t4800")
        #expect(store.membership?.fetchedAt == clock.now)
        let sent = try #require(http.requests.first)
        #expect(sent.url?.absoluteString == "https://api.appgrowstack.com/v1/people/me/segments")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer pk_KUdMabcdefghijklmnopqrst")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Install") == "i1")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Assignment") == "app_transaction:tx_1")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Storefront") == "JP")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Session") == nil)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.3.0/swift-appgrowstack/\(AppGrowStackSDK.version)")
    }

    @Test func doesNotAskAgainWithinAnHour() async {
        let http = FakeHTTP()
        http.answer = (200, #"{"segments":["a"]}"#)
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let s = segmentStack(http: http, store: MemoryAppGrowStackSegmentStore(), clock: clock)
        #expect(await s.refreshSegments())
        clock.advance(3599)
        #expect(await s.refreshSegments() == false)
        #expect(http.requests.count == 1)
        #expect(await s.refreshSegments(force: true))
        #expect(http.requests.count == 2)
        clock.advance(3601)
        http.answer = (200, #"{"segments":[]}"#)
        #expect(await s.refreshSegments())
        #expect(http.requests.count == 3)
        #expect(s.segments.isEmpty)
        #expect(s.priceTier == nil)
    }

    @Test func aFailureKeepsTheSavedSegments() async {
        let http = FakeHTTP()
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let saved = AppGrowStackSegmentMembership(ids: ["power_free"], fetchedAt: clock.now.addingTimeInterval(-7200))
        let store = MemoryAppGrowStackSegmentStore(membership: saved)
        let s = segmentStack(http: http, store: store, clock: clock)
        http.answer = (503, "")
        #expect(await s.refreshSegments() == false)
        http.answer = (200, "not json")
        #expect(await s.refreshSegments() == false)
        #expect(store.membership == saved)
        #expect(s.segments == ["power_free"])
        #expect(http.requests.count == 2)
    }

    @Test func registerWithoutAHandlerSkips() async {
        let s = segmentStack(http: FakeHTTP(), store: MemoryAppGrowStackSegmentStore(), clock: TestClock(Date()))
        let result = await withCheckedContinuation { continuation in
            Task { @MainActor in s.register(placement: "locked_feature") { continuation.resume(returning: $0) } }
        }
        #expect(result == .skipped)
        await MainActor.run {
            s.placementHandler = { placement, source, facts, tap, completion in
                let asked = placement == "locked_feature" && source == "limit" && facts["n"] == .int(3) && tap.factsMs == 40
                    && tap.sinceTapMs >= 120
                completion(asked ? .purchased : .closed)
            }
        }
        let handled = await withCheckedContinuation { continuation in
            Task { @MainActor in
                s.register(placement: "locked_feature", source: "limit", facts: ["n": .int(3)], tappedAt: .now - .milliseconds(120),
                           factsMs: 40) { continuation.resume(returning: $0) }
            }
        }
        #expect(handled == .purchased)
    }
}
