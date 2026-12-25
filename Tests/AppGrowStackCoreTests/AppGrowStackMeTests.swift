@testable import AppGrowStackCore
import Foundation
import RulesCore
import Testing

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

final class HeldHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<String, Never>] = []
    private var sent: [URLRequest] = []
    private let arrivals: AsyncStream<Void>
    private let arrived: AsyncStream<Void>.Continuation

    init() { (arrivals, arrived) = AsyncStream<Void>.makeStream() }

    var requests: [URLRequest] { lock.withLock { sent } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let body = await withCheckedContinuation { continuation in
            lock.withLock {
                sent.append(request)
                waiting.append(continuation)
            }
            arrived.yield()
        }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func waitForRequest() async {
        for await _ in arrivals { return }
    }

    func answer(_ body: String) {
        lock.withLock { waiting.removeFirst() }.resume(returning: body)
    }
}

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func meStack(http: any AppGrowStackHTTP, store: MemoryAppGrowStackMeStore = MemoryAppGrowStackMeStore(), clock: TestClock = TestClock(start),
                     assignment: AppGrowStackAssignment? = nil, storefront: String? = nil) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "i1",
                 assignment: { assignment }, storefront: { storefront }, app: app, storage: MemoryAppGrowStackStorage(),
                 deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, meStore: store, now: { clock.now })
}

private func body(groups: String = #""power_free""#, tier: String = "t4800", experiment: String = "null", state: String = "none",
                  windows: String = "[]") -> String {
    #"{"unread":[],"segments":{"ids":[\#(groups)],"computed_at":1800000000000},"price":{"tier":"\#(tier)","experiment":\#(experiment)},"#
        + #""entitlement":\#(entitlementText(state)),"offer_windows":\#(windows)}"#
}

private func entitlementText(_ state: String) -> String {
    #"{"active":\#(state == "active"),"source":null,"product_id":null,"state":"\#(state)","expires_at":null,"will_renew":null,"grant":null}"#
}

private func state(_ stack: AppGrowStack) -> String? { stack.me.saved.entitlement?.value.object?["state"]?.string }

struct AppGrowStackMeCaseTests {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases/people/me")
    static let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "json" }.map(\.lastPathComponent).sorted()

    @Test func thereAreCases() { #expect(Self.files.count >= 12) }

    @Test(arguments: files)
    func theSavedValuesFollowTheTable(_ file: String) async throws {
        let table = try #require(JSONValue.parse(Data(contentsOf: Self.folder.appending(path: file)))?.object)
        let now = try #require(date(table["now"]))
        let expected = try #require(table["expect"]?.object)
        let store = MemoryAppGrowStackMeStore(saved: saved(table["saved"]))
        let http = FakeHTTP()
        if let answer = table["answer"], !answer.isNull {
            http.answer = (200, String(decoding: try JSONEncoder().encode(answer), as: UTF8.self))
        } else {
            http.answer = (502, "{}")
        }
        let stack = meStack(http: http, store: store, clock: TestClock(now))
        await stack.me.refresh()
        #expect(http.requests.count == (expected["reads_server"]?.bool == true ? 1 : 0))
        #expect(stack.me.saved == saved(expected["saved"]))
        #expect(store.saved == saved(expected["saved"]))
    }

    private func date(_ json: JSONValue?) -> Date? { json?.number.map { Date(timeIntervalSince1970: $0 / 1000) } }

    private func saved(_ json: JSONValue?) -> AppGrowStackMeSaved {
        func part<Value>(_ name: String, _ read: (JSONValue) -> Value?) -> AppGrowStackMePart<Value>? {
            guard let part = json?.object?[name]?.object, let value = part["value"].flatMap(read), let readAt = date(part["read_at"]) else { return nil }
            return AppGrowStackMePart(value: value, readAt: readAt)
        }
        return AppGrowStackMeSaved(segments: part("segments") { AppGrowStackSegments($0) }, price: part("price") { AppGrowStackPrice($0) },
                                   entitlement: part("entitlement") { $0 }, offerWindows: part("offer_windows") { $0.array })
    }
}

struct AppGrowStackMeTests {
    @Test func theReadCarriesTheInstallTheAssignmentAndTheStorefront() async throws {
        let http = FakeHTTP()
        http.answer = (200, body(experiment: #"{"experiment":"pricing-tier-up","variant":"up","layer":"pricing","propensity":0.5}"#))
        let s = meStack(http: http, assignment: AppGrowStackAssignment(source: "app_transaction", id: "tx_1"), storefront: "JPN")
        #expect(s.segments.isEmpty && s.priceTier == nil)
        #expect(await s.me.refresh() == .all)
        #expect(s.segments == ["power_free"])
        #expect(s.priceTier == "t4800")
        #expect(s.priceExperiment == AppGrowStackPriceExperiment(experiment: "pricing-tier-up", variant: "up", layer: "pricing", propensity: 0.5))
        let sent = try #require(http.requests.first)
        #expect(sent.url?.absoluteString == "https://api.appgrowstack.com/v1/people/me")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer pk_KUdMabcdefghijklmnopqrst")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Install") == "i1")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Assignment") == "app_transaction:tx_1")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Storefront") == "JP")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.3.0/swift-appgrowstack/\(AppGrowStackSDK.version)")
        #expect(sent.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test func withoutAssignmentOrStorefrontNeitherHeaderIsSent() async throws {
        let http = FakeHTTP()
        await meStack(http: http, storefront: "ZZZ").me.refresh()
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

    @Test func callersAtTheSameTimeShareOneRequest() async {
        let http = HeldHTTP()
        let s = meStack(http: http)
        let read: @Sendable () async -> AppGrowStackMeReading = { await s.readMe(ownerClaim: nil) }
        let first = s.meState.shared(read)
        let second = s.meState.shared(read)
        await http.waitForRequest()
        let third = s.meState.shared(read)
        http.answer(body())
        #expect(await [first.value.parts, second.value.parts, third.value.parts] == [.all, .all, .all])
        #expect(http.requests.count == 1)
    }

    @Test func aPurchaseAnswerIsNotRevertedByAReadThatStartedBeforeIt() async throws {
        let http = HeldHTTP()
        let s = meStack(http: http)
        async let read = s.me.refresh()
        await http.waitForRequest()
        s.me.put(entitlement: try #require(JSONValue.parse(entitlementText("active"))))
        http.answer(body(state: "none"))
        #expect(await read == .all)
        #expect(state(s) == "active")
        #expect(s.segments == ["power_free"])
        async let next = s.me.refresh(force: true)
        await http.waitForRequest()
        http.answer(body(state: "expired"))
        _ = await next
        #expect(state(s) == "expired")
    }

    @Test func aForgottenPartIsNotBroughtBackByAReadThatStartedBeforeIt() async {
        let http = HeldHTTP()
        let s = meStack(http: http)
        async let read = s.me.refresh()
        await http.waitForRequest()
        s.me.forget(.offerWindows)
        http.answer(body(windows: #"[{"offer_id":"a"}]"#))
        _ = await read
        #expect(s.me.saved.offerWindows == nil)
        #expect(s.me.saved.isFresh(at: start) == false)
    }

    @Test func theOwnerClaimWaitsForAReadAndSendsItsOwn() async throws {
        let http = HeldHTTP()
        let s = meStack(http: http)
        let token = "Ab12Cd34Ef56Gh78Ij90Kl12Mn34Op56"
        async let read = s.me.refresh()
        await http.waitForRequest()
        async let claimed = s.claimOwner(URL(string: "https://example.com/app/owner-claim/\(token)")!)
        http.answer(body())
        await http.waitForRequest()
        http.answer(body(groups: #""internal_owner""#))
        _ = await read
        #expect(await claimed)
        #expect(http.requests.map { $0.value(forHTTPHeaderField: "AppGrowStack-Owner-Claim") } == [nil, token])
        #expect(s.segments == ["internal_owner"])
    }

    @Test func anAnswerThatIsNotJSONKeepsTheSavedValues() async {
        let http = FakeHTTP()
        let store = MemoryAppGrowStackMeStore(saved: .init(segments: .init(value: .init(ids: ["power_free"]), readAt: start)))
        http.answer = (200, "not json")
        let s = meStack(http: http, store: store)
        #expect(await s.me.refresh() == [])
        #expect(s.segments == ["power_free"])
    }

    @Test func aClockSetBackReadsAgain() {
        let saved = AppGrowStackMeSaved(segments: .init(value: .init(ids: []), readAt: start), price: .init(value: .init(tier: nil), readAt: start),
                                        entitlement: .init(value: .object([:]), readAt: start), offerWindows: .init(value: [], readAt: start))
        #expect(saved.isFresh(at: start.addingTimeInterval(900)))
        #expect(!saved.isFresh(at: start.addingTimeInterval(901)))
        #expect(!saved.isFresh(at: start.addingTimeInterval(-1)))
    }

    @Test func theSavedValuesSurviveARestart() async {
        let defaults = UserDefaults(suiteName: "me-\(UUID().uuidString)")!
        let http = FakeHTTP()
        http.answer = (200, body(state: "active"))
        let store = UserDefaultsAppGrowStackMeStore(defaults: defaults)
        let s = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "i1",
                             assignment: { nil }, storefront: { nil }, app: app, storage: MemoryAppGrowStackStorage(),
                             deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, meStore: store, now: { start })
        await s.me.refresh()
        #expect(store.saved == s.me.saved)
        #expect(store.saved?.price?.value.tier == "t4800")
    }

    @Test func aNewInstallKeepsTheGroupsAndReadsTheRestAgain() async {
        let http = FakeHTTP()
        http.answer = (200, body())
        let s = meStack(http: http)
        await s.me.refresh()
        s.forgetIdentity()
        #expect(s.segments == ["power_free"])
        #expect(s.priceTier == nil && s.me.saved.entitlement == nil && s.me.saved.offerWindows == nil)
        await s.me.refresh()
        #expect(http.requests.count == 2)
    }
}

struct AppGrowStackMePersonTests {
    @Test func anAnswerForThePersonBeforeIsNotKeptAndTheNextOneIsRead() async {
        let http = HeldHTTP()
        let stack = meStack(http: http)
        stack.adopt(AppGrowStackIdentity(personID: "uid:a", merged: false))
        async let read = stack.me.refresh(force: true)
        await http.waitForRequest()
        stack.forgetPerson()
        http.answer(body(state: "active"))
        await http.waitForRequest()
        #expect(state(stack) == nil)
        http.answer(body(state: "expired"))
        #expect(await read.contains(.entitlement))
        #expect(state(stack) == "expired")
        #expect(http.requests.map { $0.value(forHTTPHeaderField: "AppGrowStack-Person") } == ["uid:a", "none"])
    }
}
