import CampaignCore
import CampaignTesting
@testable import CampaignWebKit
import CryptoKit
import Foundation
import os
import PurchasesCore
import RulesCore
import Testing

let readyScript = #"window.agsScreenHost.postMessage(JSON.stringify({id:1,method:"ready"}))"#
let readyScriptSHA256 = Data(SHA256.hash(data: Data(readyScript.utf8))).base64EncodedString()
private let page = Data("<html><script>\(readyScript)</script></html>".utf8)
private let sha = RemoteScreenBundles.sha256(page)
private let whole = """
data: {"type":"RUN_STARTED","threadId":"t","runId":"aic_A1b2C3d4E5f6G7h8I9j0","protocolVersion":"1.0"}

data: {"type":"ACTIVITY_SNAPSHOT","messageId":"m","activityType":"a2ui-surface","content":{"a2ui_operations":[{"version":"1.0","createSurface":{}}]}}

data: {"type":"RUN_FINISHED","threadId":"t","runId":"aic_A1b2C3d4E5f6G7h8I9j0"}


"""

@MainActor
func runWebKitOnce() {
    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
}

private let otherPage = Data("<html>plain</html>".utf8)
private let otherSha = RemoteScreenBundles.sha256(otherPage)
private let ready = #"{"id":1,"method":"ready"}"#
private let origin = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: sha)

private final class SlowPrices: StorePurchasing {
    private let isSlow = OSAllocatedUnfairLock(initialState: false)
    private let waiting = OSAllocatedUnfairLock<[CheckedContinuation<Void, Never>]>(initialState: [])

    var asked: Int { waiting.withLock { $0.count } }

    func slowDown() { isSlow.withLock { $0 = true } }

    func answer() {
        let waiting = waiting.withLock { waiting in
            defer { waiting = [] }
            return waiting
        }
        waiting.forEach { $0.resume() }
    }

    func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        let isSlow = isSlow.withLock { $0 }
        if isSlow { await withCheckedContinuation { continuation in waiting.withLock { $0.append(continuation) } } }
        return PurchaseOffering(id: id, packages: [PurchasePackage(id: "$rc_annual", offering: id, productID: "app_annual", plan: .annual,
                                                                   price: isSlow ? "¥5,000" : "¥6,000")])
    }

    func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome { .cancelled }
    func restore() async -> RestoreOutcome { .nothingToRestore }
    func currentTransactions() async -> [StoreTransaction] { [] }
    func transactionUpdates() -> AsyncStream<StoreTransaction> { AsyncStream { $0.finish() } }
    func finish(_ transaction: StoreTransaction) async {}
    func storeEntitlement() async -> StoreEntitlement? { nil }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RemoteScreenHeldSurfaceTests {
    private let fetcher = FakeScreenSurfaceFetcher()
    private let host: RemoteScreenHost
    private let sink = RecordingRemoteScreenSink()
    private let prices = SlowPrices()

    init() {
        let clock = SteppedRemoteScreenClock()
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([sha: page, otherSha: otherPage]))
        host = RemoteScreenHost(bundles: bundles, purchasing: prices, clock: clock,
                                surfaces: ScreenSurfaces(fetcher: fetcher, store: MemoryScreenSurfaceStore(), clock: clock), record: sink.record)
    }

    private func request(count: Int = 5, surface: ScreenSurfaceSpec? = ScreenSurfaceSpec(task: "week_review", send: ["count"])) -> RemoteScreenRequest {
        RemoteScreenRequest(screen: RemoteScreenSpec(id: "week", sha256: sha, kind: .sheet, minHost: ["ios": "0.1.0"], facts: ["count"],
                                                     scriptSHA256: readyScriptSHA256, surface: surface),
                            placement: "week_review", facts: ["count": .int(count)])
    }

    private func lend(_ request: RemoteScreenRequest) async throws -> RemoteScreenRun {
        try #require(await host.lend(request, registeredAtMs: 0, size: CGSize(width: 390, height: 844)).run)
    }

    private func close(_ run: RemoteScreenRun, _ request: RemoteScreenRequest) {
        run.receive(ready, from: origin)
        run.nativeClose(.closeButton)
        host.giveBack(run, key: host.key(request))
    }

    private func until(_ condition: () async -> Bool) async {
        while !(await condition()), !Task.isCancelled {
            runWebKitOnce()
            await Task.yield()
        }
    }

    private func finish(_ run: RemoteScreenRun, _ index: Int) async {
        while await fetcher.asks.count <= index, !Task.isCancelled { await Task.yield() }
        await fetcher.send(whole, to: index)
        while run.setup.surface?.state != .done, !Task.isCancelled { await Task.yield() }
    }

    private func fail(_ run: RemoteScreenRun, _ index: Int) async {
        await until { await fetcher.asks.count > index }
        await fetcher.finish(index)
        await until { run.setup.surface?.state == .failed }
    }

    @Test func aFinishedScreenIsUsedAgainForTheSameFactsAndPerson() async throws {
        let run = try await lend(request())
        await finish(run, 0)
        close(run, request())
        #expect(try await lend(request()) === run)
        #expect(await fetcher.asks.count == 1)
    }

    @Test func otherFactsGetAnotherScreen() async throws {
        let run = try await lend(request())
        await finish(run, 0)
        close(run, request())
        let next = try await lend(request(count: 6))
        #expect(next !== run)
        await finish(next, 1)
        #expect(await fetcher.asks.map(\.facts) == [["count": .int(5)], ["count": .int(6)]])
    }

    @Test func anotherPersonGetsAnotherScreen() async throws {
        let run = try await lend(request())
        await finish(run, 0)
        close(run, request())
        await fetcher.signIn("person", token: "tomorrow")
        let same = try await lend(request())
        #expect(same === run)
        close(same, request())
        await fetcher.signIn("someone else", token: "other")
        host.personChanged()
        #expect(try await lend(request()) !== run)
    }

    @Test func aScreenClosedBeforeItsContentsFinishedIsNotKept() async throws {
        let run = try await lend(request())
        while await fetcher.asks.isEmpty, !Task.isCancelled { await Task.yield() }
        close(run, request())
        #expect(host.heldKeys.isEmpty)
        while await fetcher.ended == 0, !Task.isCancelled { await Task.yield() }
    }

    @Test func otherFactsThatComeWhileAScreenIsMadeMakeItAgain() async throws {
        var held = false
        let first = Task { await host.hold(request(count: 5)) }
        await Task.yield()
        let second = Task { await host.hold(request(count: 6)) }
        let both = Task {
            await first.value
            await second.value
            held = true
        }
        await until { held }
        await both.value
        await until { await fetcher.asks.count == 2 }
        let lent = await host.lend(request(count: 6), registeredAtMs: 0, size: .zero)
        #expect(lent.render == .prepared)
        await finish(try #require(lent.run), 1)
        #expect(await fetcher.asks.map(\.facts) == [["count": .int(5)], ["count": .int(6)]])
    }

    @Test func aFailedScreenIsMadeAgainWhenItIsHeld() async throws {
        let run = try await lend(request())
        await fail(run, 0)
        run.receive(ready, from: origin)
        host.giveBack(run, key: host.key(request()))
        #expect(host.heldKeys.count == 1)
        let again = Task { await host.hold(request()) }
        await until { await fetcher.asks.count == 2 }
        #expect(!run.isUsable)
        again.cancel()
    }

    @Test func aFailedScreenIsMadeAgainOnATapOnlyWhenItsContentsAreKept() async throws {
        let failed = try await lend(request())
        await fail(failed, 0)
        failed.receive(ready, from: origin)
        host.giveBack(failed, key: host.key(request()))
        #expect(try await lend(request()) === failed)
        host.giveBack(failed, key: host.key(request()))
        async let prepared = host.prepareSurface(request())
        await until { await fetcher.asks.count == 2 }
        await fetcher.send(whole, to: 1)
        #expect(await prepared)
        let run = try await lend(request())
        #expect(run !== failed)
        #expect(run.setup.surface?.state == .done)
        #expect(await fetcher.asks.count == 2)
    }

    @Test func aChangeOfPersonDropsOnlyScreensWithASurface() async throws {
        let plain = RemoteScreenRequest(screen: RemoteScreenSpec(id: "plain", sha256: otherSha, kind: .sheet, minHost: ["ios": "0.1.0"]), placement: "plain")
        let composed = try await lend(request())
        await finish(composed, 0)
        close(composed, request())
        let kept = try await lend(plain)
        kept.receive(ready, from: RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: otherSha))
        host.giveBack(kept, key: host.key(plain))
        #expect(host.heldKeys.count == 2)
        await fetcher.signIn(nil, token: nil)
        host.personChanged()
        #expect(host.heldKeys == [host.key(plain)])
        #expect(!composed.isUsable)
        #expect(kept.isUsable)
    }

    @Test func aScreenLentWhenThePersonChangedIsNotKeptWhenItComesBack() async throws {
        let run = try await lend(request())
        await finish(run, 0)
        await fetcher.signIn("someone else", token: "other")
        host.personChanged()
        close(run, request())
        #expect(host.heldKeys.isEmpty)
        #expect(!run.isUsable)
    }

    @Test func factsReadForThePersonBeforeAreNotSentForTheNextOne() async {
        var before = request()
        before.personTurn = host.personTurn
        await fetcher.signIn("someone else", token: "other")
        host.personChanged()
        #expect(await !host.prepareSurface(before))
        await host.hold(before)
        #expect(await host.lend(before, registeredAtMs: 0, size: .zero).run == nil)
        #expect(host.heldKeys.isEmpty)
        #expect(await fetcher.asks.isEmpty)
    }

    @Test(arguments: [nil, ScreenSurfaceSpec(task: "week_review", send: ["count"])])
    func aPreparedScreenIsLentWhileItsPricesAreStillBeingRead(_ surface: ScreenSurfaceSpec?) async throws {
        let first = try await lend(request(surface: surface))
        if surface != nil { await finish(first, 0) }
        close(first, request(surface: surface))
        first.receive(ready, from: origin)
        prices.slowDown()
        let holding = Task { await host.hold(request(surface: surface)) }
        await until { prices.asked == 1 }
        var lent: (run: RemoteScreenRun?, render: RemoteScreenRender, miss: RemoteScreenHeldMiss)?
        let tapping = Task { lent = await host.lend(request(surface: surface), registeredAtMs: 0, size: .zero) }
        await until { lent != nil }
        #expect(lent?.run === first)
        #expect(lent?.render == .prepared)
        #expect(first.packages.map(\.price) == ["¥6,000"])
        prices.answer()
        await holding.value
        await tapping.value
        #expect(first.packages.map(\.price) == ["¥5,000"])
    }

    @Test func pricesThatComeAfterThePersonLeftAreNotPutOnThePageBefore() async throws {
        let first = try await lend(request())
        await finish(first, 0)
        close(first, request())
        first.receive(ready, from: origin)
        prices.slowDown()
        let holding = Task { await host.hold(request()) }
        await until { prices.asked == 1 }
        await fetcher.signIn("someone else", token: "other")
        host.personChanged()
        prices.answer()
        await holding.value
        #expect(!first.isUsable)
        #expect(first.packages.map(\.price) == ["¥6,000"])
        #expect(host.heldKeys.isEmpty)
    }

    @Test func factsAreNotSentForAPersonTheHostHasNotBeenToldAboutYet() async {
        var before = request()
        before.personTurn = host.personTurn
        await fetcher.signIn("someone else", token: "other")
        #expect(await !host.prepareSurface(before))
        await host.hold(before)
        #expect(await host.lend(before, registeredAtMs: 0, size: .zero).run == nil)
        #expect(await fetcher.asks.isEmpty)
        #expect(host.personTurn == 1)
        host.personChanged()
        #expect(host.personTurn == 1)
        host.personChanged()
        #expect(host.personTurn == 2)
    }

    @Test func anOpenScreenClosesWhenThePersonLeaves() async throws {
        let composed = try await lend(request())
        composed.receive(ready, from: origin)
        composed.reveal(registeredAtMs: 0)
        var closed: [RemoteScreenCloseHow] = []
        var left = 0
        composed.onEnd = { closed.append($0) }
        composed.onLeave = { left += 1 }
        host.presenting = composed
        host.personChanged()
        composed.nativeClose(.swipe)
        #expect(left == 1)
        #expect(closed.isEmpty)
        #expect(composed.leftWithThePerson)
        #expect(!composed.isUsable)
        #expect(sink.names.contains("screen_shown"))
        #expect(!sink.names.contains("screen_closed"))
        let plain = try await lend(request(surface: nil))
        plain.receive(ready, from: origin)
        host.presenting = plain
        host.personChanged()
        #expect(plain.phase == .shown)
    }

    #if !canImport(UIKit)
    @Test func anOpenPaywallWithASurfaceIsToldThePersonChanged() async throws {
        let step = RemoteScreenPaywallStep(id: 1), above = RemoteScreenPaywallStep(id: 2)
        step.run = try await lend(request(surface: nil))
        host.paywallSteps = [1: step, 2: above]
        host.paywallOrder = [1, 2]
        host.personChanged()
        #expect(above.pending == nil)
        let composed = try await lend(request())
        step.run = composed
        host.personChanged()
        #expect(above.pending == nil)
        #expect(host.leftWithThePerson(PaywallStepHandle(1)))
        #expect(host.endStep(PaywallStepHandle(1)) == nil)
        #expect(!sink.names.contains("screen_closed"))
        above.run = try await lend(request(count: 6))
        host.personChanged()
        #expect(above.pending == .personChanged)
        #expect(await !host.reopenStep(PaywallStepHandle(1), with: request()))
    }
    #endif

    @Test func aScreenWithoutASurfaceIsUsedAgainEvenWhenItsFactsChange() async throws {
        let run = try await lend(request(surface: nil))
        close(run, request(surface: nil))
        #expect(try await lend(request(count: 6, surface: nil)) === run)
        #expect(await fetcher.asks.isEmpty)
    }
}
