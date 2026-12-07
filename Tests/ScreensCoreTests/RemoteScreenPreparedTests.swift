import Foundation
import ScreensCore
import ScreensTesting
import Testing

private let pageA = Data("<html>a</html>".utf8)
private let pageB = Data("<html>b</html>".utf8)
private let hashA = RemoteScreenBundles.sha256(pageA)
private let hashB = RemoteScreenBundles.sha256(pageB)
private let annual = RemoteScreenProduct(packageID: "$rc_annual", productID: "annual", price: "¥6,000", period: .year)

private func screen(_ id: String, _ sha: String, fallback: String = "app") -> RemoteScreenSpec {
    RemoteScreenSpec(id: id, sha256: sha, kind: .paywall, minHost: ["ios": "0.1.0"], fallback: RemoteScreenFallback(fallback)!)
}

@MainActor
private final class Haptics {
    var played: [RemoteScreenHaptic] = []
}

@MainActor
private struct Harness {
    let clock = ManualRemoteScreenClock(nowMs: 1000)
    let sink = RecordingRemoteScreenSink()
    let haptics = Haptics()
    let opener: RemoteScreenOpener

    init(stored: [String: Data] = [hashA: pageA, hashB: pageB]) {
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore(stored))
        let haptics = haptics
        opener = RemoteScreenOpener(bundles: bundles, purchasing: FakeRemoteScreenPurchasing(products: ["default": [annual]]), lang: "ja",
                                    region: "JP", platform: RemoteScreenPlatform(haptic: { haptics.played.append($0) }), clock: clock,
                                    record: sink.record)
    }

    func request(facts: [String: RemoteScreenFact] = [:]) -> RemoteScreenRequest {
        let a = screen("a", hashA, fallback: "b")
        let b = screen("b", hashB)
        return RemoteScreenRequest(screen: a, screens: ["a": a, "b": b], placement: "home_trial", source: "home", campaign: "c1",
                                   offering: "default", setVersion: 7, facts: facts)
    }

    func prepare(_ behaviors: [String: FakeRemoteScreenSurface.Behavior]) async -> RemoteScreenRun? {
        await opener.open(request(), holding: true) { shown, _ in
            FakeRemoteScreenSurface(behaviors[shown.screen.id] ?? .silent, warm: true, clock: clock, stepMs: 10)
        }
    }
}

private let origin = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashA)

@MainActor
struct RemoteScreenPreparedRunTests {
    @Test func aPreparedScreenIsReadyButRecordsNothingUntilItIsShown() async throws {
        let harness = Harness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        #expect(run.phase == .shown)
        #expect(run.held?.map(\.name) == ["screen_shown"])
        #expect(harness.sink.events.isEmpty)

        harness.clock.advance(ms: 5000)
        run.reveal(registeredAtMs: harness.clock.nowMs() - 40)
        #expect(run.held == nil)
        let shown = try #require(harness.sink.events.first)
        #expect(harness.sink.names == ["screen_shown"])
        #expect(shown.props["prepared"] == .bool(true))
        #expect(shown.props["ready_ms"] == .int(40))
        #expect(shown.props["bridge_ms"] == .int(0))
    }

    @Test func aScreenOpenedOnTapSaysItWasNotPrepared() async throws {
        let harness = Harness()
        _ = try #require(await harness.opener.open(harness.request()) { _, _ in FakeRemoteScreenSurface(.ready(height: nil)) })
        #expect(harness.sink.events.first?.props["prepared"] == .bool(false))
    }

    @Test func theTimeOnScreenCountsFromWhenItWasShown() async throws {
        let harness = Harness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        harness.clock.advance(ms: 60_000)
        run.reveal(registeredAtMs: harness.clock.nowMs())
        harness.clock.advance(ms: 3_000)
        run.nativeClose(.closeButton)
        let closed = try #require(harness.sink.events.first { $0.name == "screen_closed" })
        #expect(closed.props["seconds"] == .int(3))
    }

    @Test func whatThePageSaysWhileHiddenIsKeptForWhenItIsShown() async throws {
        let harness = Harness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        run.receive(#"{"id":2,"method":"track","args":{"name":"hero_seen"}}"#, from: origin)
        run.receive(#"{"id":3,"method":"haptic","args":{"kind":"light"}}"#, from: origin)
        #expect(harness.sink.events.isEmpty)
        #expect(harness.haptics.played.isEmpty)
        run.reveal(registeredAtMs: harness.clock.nowMs())
        #expect(harness.sink.names == ["screen_shown", "screen_action"])
        run.receive(#"{"id":4,"method":"haptic","args":{"kind":"light"}}"#, from: origin)
        #expect(harness.haptics.played == [.light])
    }

    @Test func failuresWhilePreparingAreKeptWithTheScreenThatOpened() async throws {
        let harness = Harness()
        let run = try #require(await harness.prepare(["a": .silent, "b": .ready(height: nil)]))
        #expect(run.request.screen.id == "b")
        #expect(harness.sink.events.isEmpty)
        run.reveal(registeredAtMs: harness.clock.nowMs())
        #expect(harness.sink.names == ["screen_failed", "screen_shown"])
    }

    @Test func aPreparationThatFindsNothingRecordsNothing() async {
        let harness = Harness(stored: [:])
        let run = await harness.prepare(["a": .ready(height: nil)])
        #expect(run == nil)
        #expect(harness.sink.events.isEmpty)
    }

    @Test func aRunDroppedBeforeItIsShownRecordsNothing() async throws {
        let harness = Harness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        run.tearDown()
        #expect(harness.sink.events.isEmpty)
    }
}

struct RemoteScreenPreparedTests {
    private func key(_ placement: String, sha: String = hashA, offering: String? = "default", facts: [String: RemoteScreenFact] = [:],
                     setVersion: Int = 7) -> RemoteScreenPreparedKey {
        let spec = screen("a", sha)
        return RemoteScreenPreparedKey(RemoteScreenRequest(screen: spec, placement: placement, campaign: "c1", offering: offering,
                                                           setVersion: setVersion, facts: facts))
    }

    @Test func theSameScreenIsTakenOnce() {
        var prepared = RemoteScreenPrepared<String>()
        #expect(prepared.keep("home", for: key("home"), atMs: 0).isEmpty)
        let taken = prepared.take(key("home"), atMs: 10)
        #expect(taken.item == "home")
        #expect(taken.miss == .none)
        #expect(taken.dropped.isEmpty)
        #expect(prepared.take(key("home"), atMs: 20).miss == .notPrepared)
    }

    @Test func aDifferentScreenOfferingOrFactsDropsWhatWasPrepared() {
        for asked in [key("home", sha: hashB), key("home", offering: "other"), key("home", facts: ["streak": .int(3)]),
                      key("home", setVersion: 8)] {
            var prepared = RemoteScreenPrepared<String>()
            _ = prepared.keep("home", for: key("home"), atMs: 0)
            let taken = prepared.take(asked, atMs: 10)
            #expect(taken.item == nil)
            #expect(taken.miss == .keyMismatch)
            #expect(taken.dropped == ["home"])
            #expect(prepared.count == 0)
        }
    }

    @Test func anOldPreparationIsDropped() {
        var prepared = RemoteScreenPrepared<String>()
        _ = prepared.keep("home", for: key("home"), atMs: 0)
        #expect(!prepared.has(key("home"), atMs: RemoteScreenPrepared<String>.maxAgeMs))
        let taken = prepared.take(key("home"), atMs: RemoteScreenPrepared<String>.maxAgeMs)
        #expect(taken.item == nil)
        #expect(taken.miss == .expired)
        #expect(taken.dropped == ["home"])
    }

    @Test func onePerPlacementAndTwoInAll() {
        var prepared = RemoteScreenPrepared<String>()
        _ = prepared.keep("home-1", for: key("home"), atMs: 0)
        #expect(prepared.keep("home-2", for: key("home"), atMs: 1) == ["home-1"])
        #expect(prepared.keep("settings", for: key("settings"), atMs: 2).isEmpty)
        #expect(prepared.keep("locked", for: key("locked"), atMs: 3) == ["home-2"])
        #expect(prepared.count == 2)
        #expect(prepared.has(key("settings"), atMs: 4))
        #expect(prepared.has(key("locked"), atMs: 4))
    }

    @Test func aNewSetDropsWhatWasPreparedFromTheOldOne() {
        var prepared = RemoteScreenPrepared<String>()
        _ = prepared.keep("old", for: key("home", setVersion: 7), atMs: 0)
        _ = prepared.keep("new", for: key("settings", setVersion: 8), atMs: 0)
        #expect(prepared.drop(otherThan: 8) == ["old"])
        #expect(prepared.dropAll() == ["new"])
    }

    @Test func whatDroppedAPreparationIsTheMissOfTheNextTap() {
        var prepared = RemoteScreenPrepared<String>()
        _ = prepared.keep("home", for: key("home"), atMs: 0)
        _ = prepared.keep("settings", for: key("settings"), atMs: 1)
        _ = prepared.keep("locked", for: key("locked"), atMs: 2)
        _ = prepared.keep("old", for: key("paused", setVersion: 6), atMs: 3)
        _ = prepared.drop(otherThan: 7)
        _ = prepared.keep("stale", for: key("streak"), atMs: 4)
        _ = prepared.keep("later", for: key("later"), atMs: RemoteScreenPrepared<String>.maxAgeMs + 10)
        prepared.failed("broken")
        #expect(prepared.take(key("home"), atMs: 5).miss == .evicted)
        #expect(prepared.take(key("paused", setVersion: 6), atMs: 5).miss == .staleSet)
        #expect(prepared.take(key("streak"), atMs: RemoteScreenPrepared<String>.maxAgeMs + 20).miss == .expired)
        #expect(prepared.take(key("broken"), atMs: 5).miss == .failed)
        #expect(prepared.take(key("never"), atMs: 5).miss == .notPrepared)
        _ = prepared.dropAll()
        #expect(prepared.take(key("later"), atMs: 5).miss == .evicted)
    }
}
