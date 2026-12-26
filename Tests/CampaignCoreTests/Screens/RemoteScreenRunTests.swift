import CampaignCore
import CampaignTesting
import Foundation
import PurchasesCore
import PurchasesTesting
import RulesCore
import SurfaceCore
import Testing

private let pageA = Data("<html>a</html>".utf8)
private let pageB = Data("<html>b</html>".utf8)
private let hashA = RemoteScreenBundles.sha256(pageA)
private let hashB = RemoteScreenBundles.sha256(pageB)

private let annual = RemoteScreenProduct(packageID: "$rc_annual", productID: "annual", price: "¥6,000", period: .year)

private let bought = StoreTransaction(store: .appStore, productID: "annual", originalID: "t1", purchasedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                      environment: .production, signed: "jws")

private func screen(_ id: String, _ sha: String, kind: RemoteScreenKind = .paywall, fallback: String = "skip", minHost: String = "0.1.0") -> RemoteScreenSpec {
    RemoteScreenSpec(id: id, sha256: sha, kind: kind, minHost: ["ios": minHost], fallback: RemoteScreenFallback(fallback)!)
}

private final class HeldPurchasing: StorePurchasing, @unchecked Sendable {
    let products: [RemoteScreenProduct]
    private let lock = NSLock()
    private var count = 0
    private var held: CheckedContinuation<PurchaseOutcome, Never>?

    init(_ products: [RemoteScreenProduct]) { self.products = products }

    var isHolding: Bool { lock.withLock { held != nil } }
    var purchases: Int { lock.withLock { count } }

    func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        PurchaseOffering(id: id, packages: products.map { $0.package(offering: id) })
    }

    func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome {
        await withCheckedContinuation { continuation in
            lock.withLock {
                count += 1
                held = continuation
            }
        }
    }

    func restore() async -> RestoreOutcome { .nothingToRestore }
    func currentTransactions() async -> [StoreTransaction] { [] }
    func transactionUpdates() -> AsyncStream<StoreTransaction> { AsyncStream { $0.finish() } }
    func finish(_ transaction: StoreTransaction) async {}
    func storeEntitlement() async -> StoreEntitlement? { nil }

    func finish(_ outcome: PurchaseOutcome) {
        let waiting = lock.withLock {
            let waiting = held
            held = nil
            return waiting
        }
        waiting?.resume(returning: outcome)
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<1000 where !condition() { await Task.yield() }
}

private struct CancellableBundleFetcher: RemoteScreenBundleFetching {
    let data: Data

    func fetch(sha256: String) async throws -> Data {
        try Task.checkCancellation()
        return data
    }
}

@MainActor
private struct ScreenHarness {
    let clock = ManualRemoteScreenClock(nowMs: 1000)
    let sink = RecordingRemoteScreenSink()
    let opener: RemoteScreenOpener

    init(stored: [String: Data] = [hashA: pageA, hashB: pageB],
         purchasing: (any StorePurchasing)? = FakePurchasing(screens: ["default": [annual]])) {
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore(stored))
        opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, lang: "ja", region: "JP", clock: clock, record: sink.record)
    }

    func request(bKind: RemoteScreenKind = .paywall) -> RemoteScreenRequest {
        let a = screen("a", hashA, fallback: "b")
        let b = screen("b", hashB, kind: bKind)
        return RemoteScreenRequest(screen: a, screens: ["a": a, "b": b], placement: "paywall_main", campaign: "c1")
    }

    func open(_ behaviors: [String: FakeRemoteScreenSurface.Behavior], bKind: RemoteScreenKind = .paywall, registeredAtMs: Int? = nil,
              made: ((FakeRemoteScreenSurface) -> Void)? = nil) async -> RemoteScreenRun? {
        await opener.open(request(bKind: bKind), registeredAtMs: registeredAtMs) { shown, _, _ in
            let surface = FakeRemoteScreenSurface(behaviors[shown.screen.id] ?? .silent, warm: shown.screen.id == "a", clock: clock, stepMs: 10)
            made?(surface)
            return surface
        }
    }

    func failures() -> [String] {
        sink.events.filter { $0.name == "screen_failed" }.map { "\($0.props["screen"]?.string ?? ""):\($0.props["reason"]?.string ?? "")" }
    }

    func shown() -> RemoteScreenEvent? { sink.events.first { $0.name == "screen_shown" } }
}

@MainActor
struct RemoteScreenRunTests {
    @Test func readyShowsTheFirstScreen() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        #expect(run.request.screen.id == "a")
        #expect(run.phase == .shown)
        #expect(harness.failures().isEmpty)
    }

    @Test func aPaywallThatIsShownAgainWithoutClosingKeepsItsRecord() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        run.markShown()
        run.retarget(harness.request())
        run.nativeClose(.closeButton)
        let shown = harness.sink.events.filter { $0.name == "paywall_shown" }
        let closed = harness.sink.events.filter { $0.name == "paywall_closed" }
        #expect(closed.map { $0.props["pw_id"] } == shown.map { $0.props["pw_id"] })
        #expect(run.paywallClose?.outcome == .declined)
    }

    @Test func leavingAPaywallForTheNextStepRecordsItsCloseOnceWithoutEndingTheStep() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        var ends: [RemoteScreenStepEnd] = []
        run.onStepEnd = { ends.append($0) }
        run.markShown()
        #expect(run.endStep()?.outcome == .declined)
        #expect(run.endStep()?.via == .continueFree)
        #expect(harness.sink.events.filter { $0.name == "paywall_closed" }.count == 1)
        #expect(ends == [])
        #expect(run.onStepEnd != nil)
    }

    @Test func withoutAPriceTierTheHostIsAskedForItsOwnOffering() async throws {
        let purchasing = FakePurchasing(screens: ["default": [RemoteScreenProduct(packageID: "$rc_annual", productID: "annual", price: "¥6,000", period: .year)]])
        let harness = ScreenHarness(purchasing: purchasing)
        _ = try #require(await harness.open(["a": .ready(height: nil)]))
        #expect(purchasing.offeringsAsked == ["default"])
    }

    @Test func aPaywallWithoutProductsIsNeverOpenedAndEndsInTheApp() async {
        let harness = ScreenHarness(purchasing: FakePurchasing(screens: [:]))
        var made = 0
        let run = await harness.open(["a": .ready(height: nil), "b": .ready(height: nil)]) { _ in made += 1 }
        #expect(run == nil)
        #expect(harness.failures() == ["a:no_products", "b:no_products"])
        #expect(made == 0)
    }

    @Test func withoutPurchasingAPaywallIsNeverOpened() async {
        let harness = ScreenHarness(purchasing: nil)
        let run = await harness.open(["a": .ready(height: nil), "b": .ready(height: nil)])
        #expect(run == nil)
        #expect(harness.failures() == ["a:no_products", "b:no_products"])
    }

    @Test func aPaywallWithoutProductsFallsBackToAScreenThatSellsNothing() async throws {
        let harness = ScreenHarness(purchasing: FakePurchasing(screens: [:]))
        let run = try #require(await harness.open(["a": .ready(height: nil), "b": .ready(height: nil)], bKind: .fullscreen))
        #expect(run.request.screen.id == "b")
        #expect(harness.failures() == ["a:no_products"])
    }

    @Test func aSilentScreenTimesOutAndFallsBack() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .silent, "b": .ready(height: nil)]))
        #expect(run.request.screen.id == "b")
        #expect(harness.failures() == ["a:timeout"])
    }

    @Test func aBrokenPageFallsBackAndEveryFailureEndsInTheApp() async {
        let harness = ScreenHarness()
        var surfaces: [FakeRemoteScreenSurface] = []
        let run = await harness.open(["a": .broken, "b": .broken]) { surfaces.append($0) }
        #expect(run == nil)
        #expect(harness.failures() == ["a:bridge_error", "b:bridge_error"])
        #expect(surfaces.map(\.tornDown) == [true, true])
    }

    @Test func aMessageFromAnotherOriginIsIgnored() async throws {
        let harness = ScreenHarness()
        let other = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashB)
        let run = try #require(await harness.open(["a": .readyFrom(other), "b": .ready(height: nil)]))
        #expect(run.request.screen.id == "b")
        #expect(harness.failures() == ["a:timeout"])
    }

    @Test func aSubFrameIsIgnored() {
        let origin = RemoteScreenOrigin(isMainFrame: false, scheme: RemoteScreenOrigin.scheme, host: hashA)
        #expect(!origin.accepts(sha256: hashA))
        #expect(RemoteScreenOrigin(isMainFrame: true, scheme: "https", host: hashA).accepts(sha256: hashA) == false)
        #expect(RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashA).accepts(sha256: hashA))
    }

    @Test func aMissingBundleIsSkippedBeforeAnyWebView() async throws {
        let harness = ScreenHarness(stored: [hashB: pageB])
        var made: [String] = []
        let run = try #require(await harness.open(["b": .ready(height: nil)]) { made.append($0.run?.request.screen.id ?? "?") })
        #expect(run.request.screen.id == "b")
        #expect(harness.failures() == ["a:bundle_missing"])
        #expect(made.count == 1)
    }

    @Test func aChangedBundleIsAHashMismatch() async {
        let harness = ScreenHarness(stored: [hashA: pageB])
        let run = await harness.open(["a": .ready(height: nil)])
        #expect(run == nil)
        #expect(harness.failures() == ["a:hash_mismatch", "b:bundle_missing"])
    }

    @Test func aCardOpensWithoutAskingForPrices() async throws {
        let purchasing = FakePurchasing(screens: ["default": [RemoteScreenProduct(packageID: "$rc_annual", productID: "annual", price: "¥6,000", period: .year)]])
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([hashA: pageA]))
        let opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, lang: "ja", region: "JP", clock: ManualRemoteScreenClock(),
                                        record: RecordingRemoteScreenSink().record)
        let card = RemoteScreenSpec(id: "card", sha256: hashA, kind: .card, minHost: ["ios": "0.1.0"], fallback: RemoteScreenFallback("skip")!)
        _ = try #require(await opener.open(RemoteScreenRequest(screen: card, placement: "home_top")) { _, _, _ in FakeRemoteScreenSurface(.ready(height: 80)) })
        #expect(purchasing.offeringsAsked.isEmpty)
    }

    @Test func aCardWhoseViewGoesAwayBeforeTheFetchIsNotAFailure() async throws {
        let sink = RecordingRemoteScreenSink()
        let bundles = RemoteScreenBundles(fetcher: CancellableBundleFetcher(data: pageA), store: MemoryRemoteScreenBundleStore())
        let opener = RemoteScreenOpener(bundles: bundles, purchasing: nil, lang: "ja", region: "JP", clock: ManualRemoteScreenClock(),
                                        record: sink.record)
        let card = RemoteScreenSpec(id: "card", sha256: hashA, kind: .card, minHost: ["ios": "0.1.0"], fallback: RemoteScreenFallback("skip")!)
        let request = RemoteScreenRequest(screen: card, placement: "home_top")
        let open = { @MainActor in
            await opener.open(request, recordsFailures: false, fetchesMissing: true) { _, _, _ in FakeRemoteScreenSurface(.ready(height: 80)) }
        }
        let gone = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await open() == nil
        }
        #expect(await gone.value)
        #expect(sink.events.isEmpty)
        _ = try #require(await open())
    }

    @Test func aHostTooOldIsSkipped() async {
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([hashA: pageA]))
        let sink = RecordingRemoteScreenSink()
        let opener = RemoteScreenOpener(bundles: bundles, purchasing: nil, lang: "ja", region: "JP", clock: ManualRemoteScreenClock(),
                                        record: sink.record)
        let a = screen("a", hashA, minHost: "99.0.0")
        let run = await opener.open(RemoteScreenRequest(screen: a, placement: "p")) { _, _, _ in FakeRemoteScreenSurface(.ready(height: nil)) }
        #expect(run == nil)
        #expect(sink.events.map { $0.props["reason"]?.string } == ["host_too_old"])
    }

    @Test func readyIsTakenOnce() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        let origin = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashA)
        run.receive(#"{"id":2,"method":"ready"}"#, from: origin)
        #expect(harness.sink.names.filter { $0 == "screen_shown" }.count == 1)
    }

    @Test func aSilentPageGetsNoRepliesAndTimesOut() async throws {
        let harness = ScreenHarness()
        var surface: FakeRemoteScreenSurface?
        _ = await harness.opener.open(harness.request()) { shown, _, _ in
            let made = FakeRemoteScreenSurface(.silent)
            surface = made
            return made
        }
        let delivered = surface?.delivered ?? []
        #expect(delivered.isEmpty)
        #expect(harness.failures().first == "a:timeout")
    }

    @Test func theShownEventCarriesEveryStepSinceRegister() async throws {
        let harness = ScreenHarness()
        _ = try #require(await harness.open(["a": .ready(height: nil)], registeredAtMs: 900))
        let props = try #require(harness.shown()?.props)
        #expect(props["prepare_ms"] == .int(100))
        #expect(props["webview_ms"] == .int(100))
        #expect(props["page_ms"] == .int(110))
        #expect(props["bridge_ms"] == .int(120))
        #expect(props["ready_ms"] == .int(120))
        #expect(props["warm"] == .bool(true))
    }

    @Test func aSecondPurchaseWhileOneIsRunningGetsTheSameAnswerAndIsRecordedOnce() async throws {
        let annual = RemoteScreenProduct(packageID: "$rc_annual", productID: "annual", price: "¥6,000", period: .year)
        let purchasing = HeldPurchasing([annual])
        let harness = ScreenHarness(purchasing: purchasing)
        var surface: FakeRemoteScreenSurface?
        let run = try #require(await harness.open(["a": .ready(height: nil)]) { surface = $0 })
        let origin = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashA)
        run.receive(#"{"id":2,"method":"purchase","args":{"packageId":"$rc_annual"}}"#, from: origin)
        await waitUntil { purchasing.isHolding }
        run.receive(#"{"id":3,"method":"purchase","args":{"packageId":"$rc_annual"}}"#, from: origin)
        purchasing.finish(.cancelled)
        await waitUntil { (surface?.delivered.count ?? 0) >= 3 }
        let replies = (surface?.delivered ?? []).compactMap { JSONValue.parse(Data($0.utf8))?.object }.filter { $0["id"]?.int != 1 }
        #expect(replies.map { $0["id"]?.int } == [2, 3])
        #expect(replies.map { $0["result"]?.string } == ["cancelled", "cancelled"])
        #expect(purchasing.purchases == 1)
        #expect(harness.sink.names.filter { $0 == "paywall_purchase_result" }.count == 1)
        #expect(harness.sink.names.filter { $0 == "paywall_purchase_tapped" }.count == 1)
        run.receive(#"{"id":4,"method":"purchase","args":{"packageId":"$rc_annual"}}"#, from: origin)
        await waitUntil { purchasing.isHolding }
        #expect(purchasing.purchases == 2)
        purchasing.finish(.cancelled)
    }

    @Test func aScreenRemovedByTheAppEndsTheRunOnce() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        var ends: [RemoteScreenCloseHow] = []
        var removals = 0
        run.onEnd = { ends.append($0) }
        run.onRemoved = { removals += 1 }
        run.screenWasRemoved()
        run.screenWasRemoved()
        run.nativeClose(.closeButton)
        #expect(removals == 1)
        #expect(ends.isEmpty)
        #expect(run.paywallClose == nil)
        #expect(!harness.sink.names.contains("screen_closed"))
    }

    @Test(arguments: [(PurchaseOutcome.purchased(bought), RemoteScreenCloseHow?.some(.purchased)), (PurchaseOutcome.cancelled, nil),
                      (PurchaseOutcome.failed(.network), nil)])
    func aScreenRemovedDuringAPurchaseEndsWithItsResult(_ outcome: PurchaseOutcome, _ how: RemoteScreenCloseHow?) async throws {
        let purchasing = HeldPurchasing([annual])
        let harness = ScreenHarness(purchasing: purchasing)
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        var ends: [RemoteScreenCloseHow?] = []
        run.onEnd = { ends.append($0) }
        run.onRemoved = { ends.append(nil) }
        run.receive(#"{"id":2,"method":"purchase","args":{"packageId":"$rc_annual"}}"#,
                    from: RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashA))
        await waitUntil { purchasing.isHolding }
        run.screenWasRemoved()
        #expect(ends.isEmpty)
        #expect(run.phase == .shown)
        purchasing.finish(outcome)
        await waitUntil { !ends.isEmpty }
        #expect(ends == [how])
        #expect(harness.sink.names.filter { $0 == "paywall_purchase_result" }.count == 1)
    }

    @Test(arguments: [(PurchaseOutcome.purchased(bought), PaywallStepEnd.purchased), (PurchaseOutcome.cancelled, PaywallStepEnd.closed(.action))])
    func theMinimalPaywallRemovedDuringAPurchaseEndsWithItsResult(_ outcome: PurchaseOutcome, _ end: PaywallStepEnd) async throws {
        let purchasing = HeldPurchasing([annual])
        let model = MinimalPaywallModel(appName: "App", legal: nil, purchasing: purchasing)
        var ends: [PaywallStepEnd] = []
        model.onEnd = { ends.append($0) }
        await model.load()
        let package = try #require(model.packages.first)
        let buying = Task { await model.purchase(package) }
        await waitUntil { purchasing.isHolding }
        model.screenWasRemoved()
        #expect(ends.isEmpty)
        purchasing.finish(outcome)
        await buying.value
        #expect(ends == [end])
    }

    @Test func closingEndsTheRunOnce() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        var ends: [RemoteScreenCloseHow] = []
        run.onEnd = { ends.append($0) }
        run.nativeClose(.swipe)
        run.nativeClose(.closeButton)
        #expect(ends == [.swipe])
        #expect(run.phase == .closed)
        #expect(harness.sink.names.contains("screen_closed"))
    }

    @Test func aShownScreenWhosePageDiesAsksItsHolderToTakeItDownWithoutFailing() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.open(["a": .ready(height: nil)]))
        var goneCount = 0
        var ends: [RemoteScreenCloseHow] = []
        run.onGone = { goneCount += 1 }
        run.onEnd = { ends.append($0) }
        (run.surface as? FakeRemoteScreenSurface)?.processEnded()
        #expect(goneCount == 1)
        #expect(ends.isEmpty)
        #expect(run.phase == .shown)
        #expect(harness.failures().isEmpty)
    }

    @Test func aPageThatDiesWhileLoadingFallsBack() async {
        let harness = ScreenHarness()
        var first: FakeRemoteScreenSurface?
        var goneCount = 0
        let opening = Task { await harness.open(["a": .silent, "b": .ready(height: nil)]) { if first == nil { first = $0 } } }
        await waitUntil { first?.run != nil }
        first?.run?.onGone = { goneCount += 1 }
        first?.processEnded()
        let run = await opening.value
        #expect(run?.request.screen.id == "b")
        #expect(harness.failures() == ["a:bridge_error"])
        #expect(goneCount == 0)
    }
}
