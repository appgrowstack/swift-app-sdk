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

private func screen(_ id: String, _ sha: String, fallback: String = "skip") -> RemoteScreenSpec {
    RemoteScreenSpec(id: id, sha256: sha, kind: .paywall, minHost: ["ios": "0.1.0"], fallback: RemoteScreenFallback(fallback)!)
}

@MainActor
private final class Haptics {
    var played: [RemoteScreenHaptic] = []
}

@MainActor
private struct ScreenHarness {
    let clock = ManualRemoteScreenClock(nowMs: 1000)
    let sink = RecordingRemoteScreenSink()
    let haptics = Haptics()
    let opener: RemoteScreenOpener

    init(stored: [String: Data] = [hashA: pageA, hashB: pageB], purchasing: FakePurchasing = FakePurchasing(screens: ["default": [annual]])) {
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore(stored))
        let haptics = haptics
        opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, lang: "ja",
                                    region: "JP", platform: RemoteScreenPlatform(haptic: { haptics.played.append($0) }), clock: clock,
                                    record: sink.record)
    }

    func request(facts: [String: RemoteScreenFact] = [:], offering: String = "default") -> RemoteScreenRequest {
        let a = screen("a", hashA, fallback: "b")
        let b = screen("b", hashB)
        return RemoteScreenRequest(screen: a, screens: ["a": a, "b": b], placement: "home_trial", source: "home", campaign: "c1",
                                   offering: offering, setVersion: 7, facts: facts)
    }

    func prepare(_ behaviors: [String: FakeRemoteScreenSurface.Behavior]) async -> RemoteScreenRun? {
        await opener.open(request(), holding: true) { shown, _, _ in
            FakeRemoteScreenSurface(behaviors[shown.screen.id] ?? .silent, warm: true, clock: clock, stepMs: 10)
        }
    }
}

private let origin = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: hashA)

@MainActor
struct RemoteScreenHeldRunTests {
    @Test func aPreparedScreenIsReadyButRecordsNothingUntilItIsShown() async throws {
        let harness = ScreenHarness()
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

    @Test func aHeldScreenThatCannotOpenKeepsItsFailuresToItself() async {
        let harness = ScreenHarness()
        let run = await harness.opener.open(harness.request(offering: "none"), holding: true) { _, _, _ in
            FakeRemoteScreenSurface(.ready(height: nil))
        }
        #expect(run == nil)
        #expect(harness.sink.events.isEmpty)
    }

    @Test func aTappedScreenThatCannotOpenRecordsWhyEachScreenFailed() async {
        let harness = ScreenHarness()
        let run = await harness.opener.open(harness.request(offering: "none"), holding: true, waits: false, recordsFailures: true) { _, _, _ in
            FakeRemoteScreenSurface(.ready(height: nil))
        }
        #expect(run == nil)
        #expect(harness.sink.names == ["screen_failed", "screen_failed"])
        #expect(harness.sink.events.map { $0.props["reason"] } == [.string("no_products"), .string("no_products")])
    }

    @Test func aScreenOpenedOnTapSaysItWasNotPrepared() async throws {
        let harness = ScreenHarness()
        _ = try #require(await harness.opener.open(harness.request()) { _, _, _ in FakeRemoteScreenSurface(.ready(height: nil)) })
        #expect(harness.sink.events.first?.props["prepared"] == .bool(false))
    }

    @Test func theTimeOnScreenCountsFromWhenItWasShown() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        harness.clock.advance(ms: 60_000)
        run.reveal(registeredAtMs: harness.clock.nowMs())
        harness.clock.advance(ms: 3_000)
        run.nativeClose(.closeButton)
        let closed = try #require(harness.sink.events.first { $0.name == "screen_closed" })
        #expect(closed.props["seconds"] == .int(3))
    }

    @Test func whatThePageSaysWhileHiddenIsKeptForWhenItIsShown() async throws {
        let harness = ScreenHarness()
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
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .silent, "b": .ready(height: nil)]))
        #expect(run.request.screen.id == "b")
        #expect(harness.sink.events.isEmpty)
        run.reveal(registeredAtMs: harness.clock.nowMs())
        #expect(harness.sink.names == ["screen_failed", "screen_shown"])
    }

    @Test func aPreparationThatFindsNothingRecordsNothing() async {
        let harness = ScreenHarness(stored: [:])
        let run = await harness.prepare(["a": .ready(height: nil)])
        #expect(run == nil)
        #expect(harness.sink.events.isEmpty)
    }

    @Test func aRunDroppedBeforeItIsShownRecordsNothing() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        run.tearDown()
        #expect(harness.sink.events.isEmpty)
    }

    @Test func thePageGetsItsValuesBeforeItsScriptRuns() async throws {
        let harness = ScreenHarness()
        var placed: JSONValue?
        _ = try #require(await harness.opener.open(harness.request(facts: ["habit_name": .string("読書")]), holding: true) { _, _, context in
            placed = context
            return FakeRemoteScreenSurface(.ready(height: nil))
        })
        let context = try #require(placed?.object)
        #expect(context["lang"] == .string("ja"))
        #expect(context["placement"] == .string("home_trial"))
        #expect(context["products"]?.array?.count == 1)
    }

    @Test func newFactsAndPricesGoToThePageWithoutLoadingItAgain() async throws {
        let harness = ScreenHarness()
        var surface: FakeRemoteScreenSurface?
        let request = harness.request()
        let spec = RemoteScreenSpec(id: "a", sha256: hashA, kind: .paywall, minHost: ["ios": "0.1.0"], facts: ["habit_name"])
        let run = try #require(await harness.opener.open(request.with(screen: spec), holding: true) { _, _, _ in
            let made = FakeRemoteScreenSurface(.ready(height: nil))
            surface = made
            return made
        })
        run.update(facts: [:], packages: [annual.package(offering: "default")])
        #expect(surface?.pushes.isEmpty == true)
        run.update(facts: ["habit_name": .string("散歩"), "other": .int(1)], packages: [annual.package(offering: "default")])
        let push = try #require(surface?.pushes.last?.object)
        #expect(push["push"] == .string("update"))
        #expect(push["context"]?.object?["facts"] == .object(["habit_name": .string("散歩")]))
        run.update(facts: ["habit_name": .string("散歩"), "other": .int(2)], packages: [annual.package(offering: "default")])
        #expect(surface?.pushes.count == 1)
        run.update(facts: ["habit_name": .string("散歩")], packages: [])
        #expect(surface?.pushes.count == 2)
    }

    @Test(arguments: [[], [PurchaseOffering(id: "default", packages: [])]])
    func aFailedOrEmptyReadKeepsTheProductsReadBefore(later: [PurchaseOffering]) async {
        let store = FakePurchasing(screens: ["default": [annual]])
        let harness = ScreenHarness(purchasing: store)
        let read = await harness.opener.packages(for: harness.request())
        #expect(read.map(\.id) == ["$rc_annual"])
        store.offerings = later
        #expect(await harness.opener.packages(for: harness.request()) == read)
        #expect(await harness.opener.packages(for: harness.request(offering: "other")).isEmpty)
    }

    @Test func aClosedScreenIsResetAndHeldAgainUntilTheNextTap() async throws {
        let harness = ScreenHarness()
        var surface: FakeRemoteScreenSurface?
        let run = try #require(await harness.opener.open(harness.request(), holding: true) { _, _, _ in
            let made = FakeRemoteScreenSurface(.ready(height: nil))
            surface = made
            return made
        })
        run.reveal(registeredAtMs: harness.clock.nowMs())
        harness.clock.advance(ms: 2000)
        run.nativeClose(.swipe)
        #expect(run.phase == .closed)
        run.reset()
        #expect(surface?.pauses == 1)
        #expect(surface?.pushes.last == .object(["push": .string("reset")]))
        #expect(run.phase == .shown)
        #expect(run.held?.map(\.name) == ["screen_shown"])
        #expect(harness.sink.names == ["screen_shown", "screen_closed"])
        run.reveal(registeredAtMs: harness.clock.nowMs())
        #expect(harness.sink.names == ["screen_shown", "screen_closed", "screen_shown"])
        #expect(surface?.resumes == 2)
    }

    @Test func aResetIsOnlyForAClosedScreen() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        run.reset()
        #expect(run.phase == .shown)
        #expect(run.held?.map(\.name) == ["screen_shown"])
    }

    @Test func waitingForAPageThatIsNotReadyEndsAtTheDeadline() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.opener.open(harness.request(), holding: true, waits: false) { _, _, _ in
            FakeRemoteScreenSurface(.silent)
        })
        #expect(run.phase == .loading)
        let ready = await run.waitReady(untilMs: harness.clock.nowMs() + 300)
        #expect(!ready)
    }

    @Test func waitingEndsAsSoonAsThePageIsReady() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.opener.open(harness.request(), holding: true, waits: false) { _, _, _ in
            FakeRemoteScreenSurface(.silent)
        })
        let answer = Task { @MainActor in run.receive(#"{"id":1,"method":"ready"}"#, from: origin) }
        #expect(await run.waitReady(untilMs: harness.clock.nowMs() + 300_000))
        await answer.value
    }

    @Test func aHeldScreenShownFromAnotherPlacementRecordsThatPlacement() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        var other = harness.request()
        other.placement = "settings"
        other.campaign = "c2"
        run.retarget(other)
        run.reveal(registeredAtMs: harness.clock.nowMs())
        #expect(harness.sink.events.first?.props["placement"] == .string("settings"))
        #expect(harness.sink.events.first?.props["campaign"] == .string("c2"))
    }
}

private func key(_ sha: String, lang: String = "ja", offering: String? = "default") -> RemoteScreenHeldKey {
    RemoteScreenHeldKey(sha256: sha, lang: lang, offering: offering)
}

struct RemoteScreenHeldTests {
    @Test func aHeldScreenStaysAfterItIsShownAndClosed() {
        var held = RemoteScreenHeld<String>()
        _ = held.keep("a", for: key("a"))
        #expect(held.lend(key("a")).item == "a")
        #expect(held.giveBack(key("a")).isEmpty)
        let again = held.lend(key("a"))
        #expect(again.item == "a")
        #expect(again.miss == .none)
        #expect(held.timesShown(key("a")) == 2)
    }

    @Test func atMostThreeAreHeldAndTheVisibleOnesStay() {
        var held = RemoteScreenHeld<String>()
        held.seen(key("a"))
        _ = held.keep("a", for: key("a"))
        _ = held.keep("b", for: key("b"))
        _ = held.keep("c", for: key("c"))
        let dropped = held.keep("d", for: key("d"))
        #expect(dropped == ["b"])
        #expect(Set(held.keys) == [key("a"), key("c"), key("d")])
        #expect(held.lend(key("b")).miss == .evicted)
    }

    @Test func amongTheNotVisibleTheMostShownStay() {
        var held = RemoteScreenHeld<String>()
        _ = held.keep("a", for: key("a"))
        _ = held.keep("b", for: key("b"))
        _ = held.lend(key("a"))
        _ = held.lend(key("a"))
        _ = held.giveBack(key("a"))
        _ = held.keep("c", for: key("c"))
        held.seen(key("d"))
        #expect(held.keep("d", for: key("d")) == ["b"])
        #expect(held.keep("e", for: key("e")) == ["c"])
    }

    @Test func theNewestVisibleWinsWhenAllAreVisible() {
        var held = RemoteScreenHeld<String>()
        for name in ["a", "b", "c", "d"] {
            held.seen(key(name))
            _ = held.keep(name, for: key(name))
        }
        #expect(Set(held.keys) == [key("b"), key("c"), key("d")])
    }

    @Test func aScreenOnScreenIsNeverDropped() {
        var held = RemoteScreenHeld<String>()
        _ = held.keep("a", for: key("a"))
        _ = held.lend(key("a"))
        for name in ["b", "c", "d"] {
            held.seen(key(name))
            _ = held.keep(name, for: key(name))
        }
        #expect(held.keys.contains(key("a")))
        #expect(held.dropAll().sorted() == ["c", "d"])
        #expect(held.keys == [key("a")])
        #expect(held.lend(key("c")).miss == .evicted)
    }

    @Test func theSameScreenInAnotherLanguageOrOfferingIsAKeyMismatch() {
        var held = RemoteScreenHeld<String>()
        _ = held.keep("a", for: key("a"))
        #expect(held.lend(key("a", offering: "tier_7800")).miss == .keyMismatch)
        #expect(held.lend(key("a", lang: "en")).miss == .keyMismatch)
        #expect(held.lend(key("z")).miss == .notPrepared)
    }

    @Test func aNewSetDropsScreensWhoseContentChanged() {
        var held = RemoteScreenHeld<String>()
        _ = held.keep("a", for: key("a"))
        _ = held.keep("b", for: key("b"))
        #expect(held.keepOnly(sha256s: ["b"]) == ["a"])
        #expect(held.lend(key("a")).miss == .staleSet)
    }

    @Test func aFailedScreenSaysSoAndKeepingItAgainClearsThat() {
        var held = RemoteScreenHeld<String>()
        _ = held.keep("a", for: key("a"))
        #expect(held.remove(key("a"), as: .failed) == "a")
        #expect(held.lend(key("a")).miss == .failed)
        _ = held.keep("a2", for: key("a"))
        #expect(held.lend(key("a")).miss == .none)
    }

    @Test func aScreenOpenedOnTapIsHeldAfterwards() {
        var held = RemoteScreenHeld<String>()
        #expect(held.lendNew("a", for: key("a")).isEmpty)
        #expect(held.isLent(key("a")))
        _ = held.giveBack(key("a"))
        #expect(held.item(key("a")) == "a")
    }
}

@MainActor
struct RemoteScreenHeldGoneTests {
    @Test func aReadyScreenIsUsable() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        #expect(run.isUsable)
    }

    @Test func aReadyScreenWhosePageProcessEndedIsNotUsable() async throws {
        let harness = ScreenHarness()
        let run = try #require(await harness.prepare(["a": .ready(height: nil)]))
        let surface = try #require(run.surface as? FakeRemoteScreenSurface)
        surface.processEnded()
        #expect(run.phase == .shown)
        #expect(!run.isUsable)
    }
}
