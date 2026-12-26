@testable import CampaignCore
import CampaignTesting
import Foundation
import RulesCore
import SurfaceCore
import Testing

@MainActor
private func until(_ condition: () async -> Bool) async {
    while !(await condition()) {
        guard !Task.isCancelled else { return }
        await Task.yield()
    }
}

private let call = "aic_A1b2C3d4E5f6G7h8I9j0"
private let started = #"data: {"type":"RUN_STARTED","threadId":"\#(call)","runId":"\#(call)","protocolVersion":"1.0"}"# + "\n\n"
private let first = #"{"version":"1.0","createSurface":{"surfaceId":"main"}}"#
private let second = #"{"version":"1.0","updateComponents":{"surfaceId":"main"}}"#
private let snapshot = #"data: {"type":"ACTIVITY_SNAPSHOT","messageId":"m","activityType":"a2ui-surface","content":{"a2ui_operations":[\#(first)]}}"# + "\n\n"
private let delta = #"data: {"type":"ACTIVITY_DELTA","messageId":"m","activityType":"a2ui-surface","patch":[{"op":"add","path":"/a2ui_operations/-","value":\#(second)}]}"# + "\n\n"
private let finished = #"data: {"type":"RUN_FINISHED","threadId":"\#(call)","runId":"\#(call)"}"# + "\n\n"
private let whole = started + snapshot + delta + finished

private func ask(_ count: Int = 1) -> ScreenSurfaceAsk {
    ScreenSurfaceAsk(sha256: "a", task: "week_review", lang: "ja", facts: ["count": .int(count)])
}

private extension ScreenSurfaces {
    func open(_ ask: ScreenSurfaceAsk) -> ScreenSurfaceFeed { open(ask, for: person()) }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ScreenSurfacesTests {
    private let clock = SteppedRemoteScreenClock()
    private let fetcher = FakeScreenSurfaceFetcher()
    private let store = MemoryScreenSurfaceStore()

    private func make() -> ScreenSurfaces { ScreenSurfaces(fetcher: fetcher, store: store, clock: clock) }

    private func compose(_ surfaces: ScreenSurfaces, _ ask: ScreenSurfaceAsk, index: Int) async -> ScreenSurfaceFeed {
        let feed = surfaces.open(ask)
        await until { await fetcher.asks.count == index + 1 }
        await fetcher.send(whole, to: index)
        #expect(await feed.finished())
        await surfaces.written()
        return feed
    }

    @Test func whatArrivesIsPassedOnAsItComes() async {
        let feed = make().open(ask())
        var arrived: [ScreenSurface] = []
        feed.onArrival = { arrived.append($0) }
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await until { arrived.count == 1 }
        #expect(feed.surface.state == .live)
        #expect(feed.call == call)
        await fetcher.send(delta)
        await until { arrived.count == 2 }
        await fetcher.send(finished)
        #expect(await feed.finished())
        #expect(arrived.map(\.state) == [.live, .live, .done])
        #expect(arrived.map(\.operations.count) == [1, 1, 0])
        #expect(feed.surface.operations == [JSONValue.parse(first), JSONValue.parse(second)])
    }

    @Test func aFinishedSurfaceIsKeptAcrossLaunchesAndCanStillBeReported() async {
        _ = await compose(make(), ask(), index: 0)
        let next = make()
        let feed = next.open(ask())
        #expect(await feed.finished())
        #expect(feed.surface.operations.count == 2)
        feed.report()
        await until { await fetcher.reports == [call] }
        #expect(await fetcher.asks.count == 1)
    }

    @Test func otherFactsAreComposedAgain() async {
        let surfaces = make()
        _ = await compose(surfaces, ask(1), index: 0)
        _ = await compose(surfaces, ask(2), index: 1)
        #expect(await surfaces.prepare(ask(1)))
        #expect(await fetcher.asks.count == 2)
    }

    @Test func onlyAFinishedSurfaceIsKept() async {
        let surfaces = make()
        let feed = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await fetcher.finish()
        #expect(await !feed.finished())
        #expect(feed.surface.state == .failed)
        #expect(feed.surface.operations.count == 1)
        await surfaces.written()
        #expect(await store.stored == nil)
        _ = await compose(surfaces, ask(), index: 1)
    }

    @Test func theSameSurfaceIsNotAskedForTwiceAtOnce() async {
        let surfaces = make()
        let one = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await until { one.surface.operations.count == 1 }
        let two = surfaces.open(ask())
        await until { two.surface.operations.count == 1 }
        #expect(two.call == call)
        await fetcher.send(delta + finished)
        #expect(await one.finished())
        #expect(await two.finished())
        #expect(two.surface.operations.count == 2)
        #expect(await fetcher.asks.count == 1)
    }

    @Test func readingStopsOnlyWhenNobodyIsLeft() async {
        let surfaces = make()
        let one = surfaces.open(ask())
        let two = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await until { one.surface.operations.count == 1 && two.surface.operations.count == 1 }
        one.stop()
        await fetcher.send(delta)
        await until { two.surface.operations.count == 2 }
        #expect(one.surface.operations.count == 1)
        #expect(await fetcher.ended == 0)
        two.stop()
        await until { await fetcher.ended == 1 }
        #expect(await store.stored == nil)
    }

    @Test func aSurfaceClosedHalfwayIsAskedForAgainFromTheStart() async {
        let surfaces = make()
        let closed = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        closed.stop()
        _ = await compose(surfaces, ask(), index: 1)
    }

    @Test func aFeedNobodyHoldsStopsReading() async {
        let surfaces = make()
        var feed: ScreenSurfaceFeed? = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await feed?.lookup?.value
        feed = nil
        await fetcher.send(started)
        await until { await fetcher.ended == 1 }
    }

    @Test func twentySecondsIsTheLimit() async {
        let surfaces = make()
        let feed = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await until { feed.surface.operations.count == 1 }
        clock.advance(ms: 19_999)
        #expect(feed.surface.state == .live)
        clock.advance(ms: 1)
        #expect(await !feed.finished())
        #expect(feed.surface.state == .failed)
        await until { await fetcher.ended == 1 }
    }

    @Test(arguments: [("person", nil), ("person", ""), (nil, "token"), ("", "token")] as [(String?, String?)])
    func withoutAPersonOrATokenNothingIsAskedFor(_ person: String?, _ token: String?) async {
        await fetcher.signIn(person, token: token)
        let feed = make().open(ask())
        #expect(await !feed.finished())
        #expect(feed.surface == ScreenSurface(state: .failed))
        #expect(await fetcher.asks.isEmpty)
    }

    @Test func offlineFailsAndTheNextScreenTriesAgain() async {
        let surfaces = make()
        let feed = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.finish(throwing: URLError(.notConnectedToInternet))
        #expect(await !feed.finished())
        _ = await compose(surfaces, ask(), index: 1)
    }

    @Test func aNewTokenForTheSamePersonIsNotAnotherPerson() async {
        let surfaces = make()
        let first = await compose(surfaces, ask(), index: 0)
        await fetcher.signIn("person", token: "tomorrow")
        #expect(surfaces.belongsToCurrentPerson(first))
        for surfaces in [surfaces, make()] {
            let feed = surfaces.open(ask())
            #expect(await feed.finished())
            #expect(feed.surface.operations.count == 2)
        }
        #expect(await fetcher.asks.count == 1)
        _ = await compose(surfaces, ask(2), index: 1)
        #expect(await fetcher.composeTokens == ["token", "tomorrow"])
    }

    @Test(arguments: [nil, "", "someone else"] as [String?])
    func whatWasKeptForAnotherPersonIsNotShownAndRemoved(_ person: String?) async {
        _ = await compose(make(), ask(), index: 0)
        #expect(await store.stored != nil)
        await fetcher.signIn(person, token: "token")
        let surfaces = make()
        let feed = surfaces.open(ask())
        await feed.lookup?.value
        await surfaces.written()
        #expect(await store.stored == nil)
        #expect(feed.surface.operations.isEmpty)
        feed.stop()
    }

    @Test func anotherPersonCutsWhatIsBeingComposed() async {
        let surfaces = make()
        let old = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.signIn("someone else", token: "other")
        let new = surfaces.open(ask())
        await until { await fetcher.asks.count == 2 }
        #expect(await !old.finished())
        await until { await fetcher.ended == 1 }
        #expect(new.surface.state == .live)
        #expect(!surfaces.belongsToCurrentPerson(old))
        #expect(await fetcher.composeTokens == ["token", "other"])
        new.stop()
    }

    @Test func aSurfaceThatFinishesAfterThePersonChangedIsNotKept() async {
        let surfaces = make()
        let old = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.signIn("someone else", token: "other")
        await fetcher.send(whole)
        #expect(await old.finished())
        await until { await fetcher.ended == 1 }
        await surfaces.keepOnly(sha256s: ["a"])
        await surfaces.written()
        #expect(await store.stored == nil)
    }

    @Test(arguments: [nil, "someone else"] as [String?])
    func aChangeOfPersonRemovesWhatIsKeptWithoutWaitingForAScreen(_ next: String?) async {
        let surfaces = make()
        _ = await compose(surfaces, ask(), index: 0)
        #expect(await store.stored != nil)
        await fetcher.signIn(next, token: "other")
        surfaces.personChanged()
        await until { await store.stored == nil }
    }

    @Test func aChangeOfPersonCutsWhatIsBeingReadAtOnce() async {
        let surfaces = make()
        let feed = surfaces.open(ask())
        await until { await fetcher.asks.count == 1 }
        await fetcher.signIn(nil, token: nil)
        surfaces.personChanged()
        #expect(feed.surface.state == .failed)
        await until { await fetcher.ended == 1 }
    }

    @Test func whatIsNotInTheSetIsRemoved() async {
        let surfaces = make()
        _ = await compose(surfaces, ask(), index: 0)
        await surfaces.keepOnly(sha256s: ["a", "b"])
        await surfaces.written()
        #expect(await store.stored != nil)
        await surfaces.keepOnly(sha256s: ["b"])
        await surfaces.written()
        #expect(await store.stored == nil)
        _ = await compose(surfaces, ask(), index: 1)
    }

    @Test func theUserTokenIsNotWritten() async throws {
        _ = await compose(make(), ask(), index: 0)
        let text = String(decoding: try #require(await store.stored), as: UTF8.self)
        #expect(!text.contains("token"))
    }

    @Test func onlyTheLatestAreKept() {
        var archive = ScreenSurfaceArchive(person: "p")
        for index in 0 ..< 25 { archive.keep(.init(key: "\(index)", screen: "a", call: call, operations: [.object([:])])) }
        let read = ScreenSurfaceArchive(data: archive.data)
        #expect(read.kept.map(\.key) == (5 ..< 25).reversed().map(String.init))
        #expect(ScreenSurfaceArchive(data: Data("{".utf8)).person == nil)
    }

    @Test func aCancelledPreparationStopsReading() async {
        let surfaces = make()
        let preparing = Task { await surfaces.prepare(ask()) }
        await until { await fetcher.asks.count == 1 }
        preparing.cancel()
        #expect(await !preparing.value)
        await until { await fetcher.ended == 1 }
    }

    @Test func theFileStoreReadsWhatItWroteAndRemovesIt() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileScreenSurfaceStore(directory: directory)
        #expect(await file.load() == nil)
        await file.save(Data("a".utf8))
        #expect(await file.load() == Data("a".utf8))
        await file.remove()
        #expect(await file.load() == nil)
    }
}

private let page = Data("<html>card</html>".utf8)
private let sha = RemoteScreenBundles.sha256(page)

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RemoteScreenRunSurfaceTests {
    private let clock = SteppedRemoteScreenClock()
    private let fetcher = FakeScreenSurfaceFetcher()
    private let sink = RecordingRemoteScreenSink()

    private func request(count: Int = 5, surface: ScreenSurfaceSpec? = ScreenSurfaceSpec(task: "week_review", send: ["count"])) -> RemoteScreenRequest {
        RemoteScreenRequest(screen: RemoteScreenSpec(id: "card", sha256: sha, kind: .card, minHost: ["ios": "0.1.0"], facts: ["count"], surface: surface),
                            placement: "home", facts: ["count": .int(count)])
    }

    private func opener(_ store: MemoryScreenSurfaceStore = MemoryScreenSurfaceStore(), connected: Bool = true) -> RemoteScreenOpener {
        RemoteScreenOpener(bundles: RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([sha: page])),
                           purchasing: nil, lang: "ja", region: "JP", clock: clock,
                           surfaces: connected ? ScreenSurfaces(fetcher: fetcher, store: store, clock: clock) : nil, record: sink.record)
    }

    private func open(_ opener: RemoteScreenOpener, _ request: RemoteScreenRequest,
                      _ behavior: FakeRemoteScreenSurface.Behavior = .ready(height: 200)) async throws
        -> (run: RemoteScreenRun, page: FakeRemoteScreenSurface, context: JSONValue) {
        var context = JSONValue.null
        let page = FakeRemoteScreenSurface(behavior)
        let run = try #require(await opener.open(request, waits: false) { _, _, given in
            context = given
            return page
        })
        return (run, page, context)
    }

    private func send(_ run: RemoteScreenRun, _ text: String) {
        run.receive(text, from: RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: sha))
    }

    @Test func theScreenStartsWaitingAndGetsWhatArrives() async throws {
        let (run, page, context) = try await open(opener(), request())
        #expect(context.object?["surface"] == ScreenSurface(state: .live).json)
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(whole)
        await until { run.setup.surface?.state == .done }
        #expect(page.pushes.compactMap { $0.object?["push"]?.string }.allSatisfy { $0 == "surface" })
        #expect(page.pushes.last?.object?["state"] == .string("done"))
        #expect(page.pushes.flatMap { $0.object?["operations"]?.array ?? [] } == run.setup.surface?.operations)
        #expect(run.isReusable)
    }

    @Test func aPreparedSurfaceIsInTheContextFromTheStart() async throws {
        let opener = opener()
        let preparing = Task { await opener.prepareSurface(request()) }
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(whole)
        #expect(await preparing.value)
        let (_, page, context) = try await open(opener, request())
        #expect(context.object?["surface"]?.object?["state"] == .string("done"))
        #expect(context.object?["surface"]?.object?["operations"]?.array?.count == 2)
        #expect(page.pushes.isEmpty)
        #expect(await fetcher.asks.count == 1)
    }

    @Test func whatArrivesBeforeThePageListensIsDeliveredWithItsFirstMessage() async throws {
        let (run, page, _) = try await open(opener(), request(), .silent)
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await until { run.setup.surface?.operations.count == 1 }
        #expect(page.delivered.isEmpty)
        send(run, #"{"id":1,"method":"ready","args":{"height":200}}"#)
        #expect(page.pushes.count == 1)
        #expect(page.pushes.first?.object?["operations"]?.array?.count == 1)
        #expect(JSONValue.parse(page.delivered.last ?? "")?.object?["id"] == .int(1))
        await fetcher.send(delta + finished)
        await until { run.setup.surface?.state == .done }
        #expect(page.pushes.flatMap { $0.object?["operations"]?.array ?? [] }.count == 2)
    }

    @Test func closingStopsReadingAndTheScreenIsNotUsedAgain() async throws {
        let (run, page, _) = try await open(opener(), request())
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(started + snapshot)
        await until { page.pushes.count == 1 }
        run.nativeClose(.closeButton)
        await until { await fetcher.ended == 1 }
        #expect(page.pushes.count == 1)
        #expect(run.setup.surface?.state == .failed)
        #expect(!run.isReusable)
    }

    @Test func tearingDownStopsReading() async throws {
        let (run, _, _) = try await open(opener(), request())
        await until { await fetcher.asks.count == 1 }
        run.tearDown()
        await until { await fetcher.ended == 1 }
    }

    @Test func aReportIsSentForTheCallThatComposedTheScreen() async throws {
        let (run, _, _) = try await open(opener(), request())
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(whole)
        await until { run.setup.surface?.state == .done }
        send(run, #"{"id":2,"method":"report"}"#)
        await until { await fetcher.reports == [call] }
        #expect(sink.events.last?.props["action"] == .string("report_surface"))
    }

    @Test func withoutAConnectionTheScreenShowsItsOwnContent() async throws {
        let (run, _, context) = try await open(opener(connected: false), request())
        #expect(context.object?["surface"] == ScreenSurface(state: .failed).json)
        #expect(run.composes(request(count: 6), nil))
        #expect(await !opener(connected: false).prepareSurface(request()))
    }

    @Test func aScreenWithoutASurfaceAsksNothing() async throws {
        let opener = opener()
        let (run, page, context) = try await open(opener, request(surface: nil))
        #expect(context.object?["surface"] == nil)
        #expect(run.composes(request(count: 9, surface: nil), opener.surfaces))
        #expect(run.isReusable)
        #expect(page.pushes.isEmpty)
        #expect(await !opener.prepareSurface(request(surface: nil)))
        #expect(await fetcher.asks.isEmpty)
    }

    @Test func aHeldScreenIsForItsFactsAndItsPerson() async throws {
        let opener = opener()
        let (run, _, _) = try await open(opener, request())
        await until { await fetcher.asks.count == 1 }
        #expect(run.composes(request(), opener.surfaces))
        #expect(!run.composes(request(count: 6), nil))
        await fetcher.signIn("person", token: "tomorrow")
        #expect(run.composes(request(), opener.surfaces))
        await fetcher.signIn("someone else", token: "other")
        #expect(!run.composes(request(), opener.surfaces))
        run.tearDown()
    }

    @Test func aGivenSurfaceIsShownWithoutAsking() async throws {
        var given = request()
        given.surface = ScreenSurface(state: .done, operations: [try #require(JSONValue.parse(first))])
        let (_, _, context) = try await open(opener(), given)
        #expect(context.object?["surface"] == given.surface?.json)
        #expect(await fetcher.asks.isEmpty)
    }
}

@MainActor
private final class AppSettings {
    var applied: [RemoteScreenApply] = []
    var result = RemoteScreenApplyResult.done
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func apply(_ apply: RemoteScreenApply) async -> RemoteScreenApplyResult {
        applied.append(apply)
        await withCheckedContinuation { waiting.append($0) }
        return result
    }

    func answer() {
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RemoteScreenRunDialogTests {
    private let clock = SteppedRemoteScreenClock()
    private let fetcher = FakeScreenSurfaceFetcher()
    private let sink = RecordingRemoteScreenSink()
    private let settings = AppSettings()

    private func open(holding: Bool = false) async throws -> (run: RemoteScreenRun, page: FakeRemoteScreenSurface) {
        let opener = RemoteScreenOpener(
            bundles: RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([sha: page])),
            purchasing: nil, lang: "ja", region: "JP", clock: clock,
            surfaces: ScreenSurfaces(fetcher: fetcher, store: MemoryScreenSurfaceStore(), clock: clock),
            applies: [RemoteScreenAppApply("set_week_times", args: ["times": RemoteScreenActionArg(.int, required: true)], run: settings.apply)],
            record: sink.record)
        let request = RemoteScreenRequest(
            screen: RemoteScreenSpec(id: "card", sha256: sha, kind: .card, minHost: ["ios": "0.1.0"], facts: ["count"],
                                     surface: ScreenSurfaceSpec(task: "week_review", send: ["count"])),
            placement: "home", facts: ["count": .int(5)])
        let page = FakeRemoteScreenSurface(.ready(height: 200))
        let run = try #require(await opener.open(request, holding: holding, waits: false) { _, _, _ in page })
        return (run, page)
    }

    private func composed(_ run: RemoteScreenRun) async {
        await until { await fetcher.asks.count == 1 }
        await fetcher.send(whole)
        await until { run.setup.surface?.state == .done }
    }

    private func send(_ run: RemoteScreenRun, _ text: String) {
        run.receive(text, from: RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: sha))
    }

    private func turn(_ run: RemoteScreenRun, id: Int, n: Int, _ answers: String) {
        send(run, #"{"id":\#(id),"method":"turn","args":{"n":\#(n),"step":"pace","answers":\#(answers)}}"#)
    }

    private func apply(_ run: RemoteScreenRun, id: Int, tap: Int = 1) {
        send(run, #"{"id":\#(id),"method":"apply","args":{"name":"set_week_times","args":{"times":3},"before":{"times":5},"tap":\#(tap)}}"#)
    }

    private func result(_ page: FakeRemoteScreenSurface, id: Int) -> String? {
        page.delivered.compactMap { JSONValue.parse($0)?.object }.first { $0["id"] == .int(id) }?["result"]?.string
    }

    private func finish(turn index: Int, call: String) async {
        await until { await fetcher.asks.count == index + 1 }
        await fetcher.send(whole.replacingOccurrences(of: "aic_A1b2C3d4E5f6G7h8I9j0", with: call), to: index)
    }

    @Test func aTurnIsComposedFromTheFirstCallAndReachesThePageWithItsNumber() async throws {
        let (run, page) = try await open()
        await composed(run)
        turn(run, id: 2, n: 1, #"{"want":"easier"}"#)
        await finish(turn: 1, call: "aic_second00000000000000")
        await until { run.setup.surface?.turns[1]?.state == .done }
        #expect(await fetcher.asks[1].turn == ScreenSurfaceTurn(step: "pace", answers: ["want": .string("easier")], thread: call, after: call))
        #expect(await fetcher.asks[1].facts == ["count": .int(5)])
        let pushed = page.pushes.filter { $0.object?["turn"] == .int(1) }
        #expect(pushed.flatMap { $0.object?["operations"]?.array ?? [] }.count == 2)
        #expect(run.setup.surface?.operations.count == 2)
    }

    @Test func aTurnFollowsTheCallItsAnswersCameFrom() async throws {
        let (run, _) = try await open()
        await composed(run)
        turn(run, id: 2, n: 1, #"{"want":"easier"}"#)
        await finish(turn: 1, call: "aic_second00000000000000")
        await until { run.setup.surface?.turns[1]?.state == .done }
        turn(run, id: 3, n: 2, #"{"want":"easier","times":3}"#)
        await finish(turn: 2, call: "aic_third000000000000000")
        turn(run, id: 4, n: 3, #"{"want":"more"}"#)
        await finish(turn: 3, call: "aic_fourth00000000000000")
        #expect(await fetcher.asks.map(\.turn?.after) == [nil, call, "aic_second00000000000000", call])
        #expect(await fetcher.asks.dropFirst().allSatisfy { $0.turn?.thread == call })
    }

    @Test func aTurnWithoutAFirstCallFailsAtOnce() async throws {
        let (run, page) = try await open()
        turn(run, id: 2, n: 1, #"{"want":"easier"}"#)
        #expect(run.setup.surface?.turns[1]?.state == .failed)
        #expect(page.pushes.last?.object?["state"] == .string("failed"))
        run.tearDown()
    }

    @Test func aReportOfATurnIsForItsOwnCall() async throws {
        let (run, _) = try await open()
        await composed(run)
        turn(run, id: 2, n: 1, #"{"want":"easier"}"#)
        await finish(turn: 1, call: "aic_second00000000000000")
        await until { run.setup.surface?.turns[1]?.state == .done }
        send(run, #"{"id":3,"method":"report","args":{"n":1}}"#)
        await until { await fetcher.reports == ["aic_second00000000000000"] }
    }

    @Test func closingStopsReadingATurn() async throws {
        let (run, _) = try await open()
        await composed(run)
        await until { await fetcher.ended == 1 }
        turn(run, id: 2, n: 1, #"{"want":"easier"}"#)
        await until { await fetcher.asks.count == 2 }
        run.nativeClose(.closeButton)
        await until { await fetcher.ended == 2 }
    }

    @Test func theSameTapAsksTheAppOnceAndBothGetTheAnswer() async throws {
        let (run, page) = try await open()
        apply(run, id: 2)
        apply(run, id: 3)
        await until { settings.applied.count == 1 }
        #expect(result(page, id: 2) == nil)
        settings.answer()
        await until { result(page, id: 3) != nil }
        #expect(result(page, id: 2) == "done")
        #expect(result(page, id: 3) == "done")
        apply(run, id: 4)
        #expect(result(page, id: 4) == "done")
        #expect(settings.applied == [RemoteScreenApply(name: "set_week_times", args: ["times": .int(3)], before: ["times": .int(5)], tap: 1)])
        #expect(sink.events.filter { $0.props["action"] == .string("apply") }.count == 1)
        run.tearDown()
    }

    @Test func aRefusedTapAsksTheAppAgain() async throws {
        settings.result = .refused
        let (run, page) = try await open()
        for id in 2...3 {
            apply(run, id: id)
            await until { settings.applied.count == id - 1 }
            settings.answer()
            await until { result(page, id: id) == "refused" }
        }
        run.tearDown()
    }

    @Test func theAppFinishesWhatItStartedWhenTheCardIsClosed() async throws {
        let (run, page) = try await open()
        apply(run, id: 2)
        await until { settings.applied.count == 1 }
        run.nativeClose(.closeButton)
        #expect(run.phase == .closed)
        settings.answer()
        await until { result(page, id: 2) == "done" }
        #expect(run.phase == .closed)
    }

    @Test func anAnswerForTheShowingBeforeIsRecordedButDoesNotCountForTheNext() async throws {
        let (run, page) = try await open()
        await composed(run)
        apply(run, id: 2)
        await until { settings.applied.count == 1 }
        run.nativeClose(.closeButton)
        run.reset()
        run.reveal(registeredAtMs: 0)
        settings.answer()
        await until { sink.events.contains { $0.props["result"] == .string("done") } }
        #expect(result(page, id: 2) == nil)
        apply(run, id: 3)
        await until { settings.applied.count == 2 }
        settings.answer()
        await until { result(page, id: 3) == "done" }
        run.tearDown()
    }

    @Test func aScreenNobodySeesChangesNothingAndAsksNothing() async throws {
        let (run, page) = try await open(holding: true)
        await composed(run)
        apply(run, id: 2)
        turn(run, id: 3, n: 1, #"{"want":"easier"}"#)
        #expect(result(page, id: 2) == "failed")
        #expect(settings.applied.isEmpty)
        #expect(await fetcher.asks.count == 1)
        run.tearDown()
    }

    @Test func answeringLastsThirtyMinutesAfterTheLastAnswer() async throws {
        let (run, _) = try await open()
        #expect(!run.isAnswering)
        send(run, #"{"id":2,"method":"track","args":{"name":"surface_answer","props":{"input":"want","option":"easier"}}}"#)
        #expect(run.isAnswering)
        clock.advance(ms: 20 * 60_000)
        apply(run, id: 3)
        await until { settings.applied.count == 1 }
        clock.advance(ms: 40 * 60_000)
        #expect(run.isAnswering)
        settings.answer()
        await until { sink.events.contains { $0.props["action"] == .string("apply") } }
        clock.advance(ms: 29 * 60_000)
        #expect(run.isAnswering)
        clock.advance(ms: 60_000)
        #expect(!run.isAnswering)
        run.tearDown()
    }
}
