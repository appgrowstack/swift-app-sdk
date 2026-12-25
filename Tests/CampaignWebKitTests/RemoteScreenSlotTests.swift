#if canImport(AppKit) && !canImport(UIKit)
import AppKit
import CampaignCore
import CampaignTesting
@testable import CampaignWebKit
import Foundation
import RulesCore
import SwiftUI
import Testing

private let page = Data("<html><body><p style=\"margin:0;height:calc(var(--ags-text-scale)*1000px)\">card</p><script>\(readyScript)</script></body></html>".utf8)
private let sha = RemoteScreenBundles.sha256(page)

@MainActor
@Observable
private final class Tabs {
    var hasCard = true
}

private struct Home: View {
    let tabs: Tabs
    let host: RemoteScreenHost

    var body: some View {
        VStack {
            if tabs.hasCard { RemoteScreenSlot("home") }
        }
        .frame(width: 300, height: 300)
        .environment(\.remoteScreenHost, host)
    }
}

@MainActor
@Observable
private final class Chosen {
    var tab = 0
    var isAway = false
}

private struct TwoTabs: View {
    @Bindable var chosen: Chosen
    let host: RemoteScreenHost

    var body: some View {
        TabView(selection: $chosen.tab) {
            RemoteScreenSlot("home").tag(0).tabItem { Text("0") }
            Text("1").tag(1).tabItem { Text("1") }.onAppear { chosen.isAway = true }
        }
        .frame(width: 300, height: 300)
        .environment(\.remoteScreenHost, host)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RemoteScreenSlotTests {
    private let fetcher = FakeScreenSurfaceFetcher()
    private let host: RemoteScreenHost

    init() {
        let clock = SteppedRemoteScreenClock()
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([sha: page]))
        host = RemoteScreenHost(bundles: bundles, purchasing: nil, clock: clock,
                                surfaces: ScreenSurfaces(fetcher: fetcher, store: MemoryScreenSurfaceStore(), clock: clock), record: { _ in })
    }

    private func resolve(count: @escaping @MainActor () -> Int = { 5 }, surface: Bool = true) {
        host.inlineResolver = { placement, facts in
            RemoteScreenRequest(screen: RemoteScreenSpec(id: "card", sha256: sha, kind: .card, minHost: ["ios": "0.1.0"], facts: ["count"],
                                                         scriptSHA256: readyScriptSHA256,
                                                         surface: surface ? ScreenSurfaceSpec(task: "week_review", send: ["count"]) : nil),
                                placement: placement, facts: ["count": .int(count())].merging(facts) { $1 })
        }
    }

    private func until(_ condition: () async -> Bool) async {
        while !(await condition()), !Task.isCancelled {
            runWebKitOnce()
            await Task.yield()
        }
    }

    private func ask(_ host: RemoteScreenHost) -> RemoteScreenCard.Ask {
        RemoteScreenCard.Ask(host: host, placement: "home", facts: [:], height: 64...160, width: 300)
    }

    @Test func aCardRemovedFromTheScreenStopsReading() async {
        resolve()
        var shown = 0
        host.onShown = { _ in shown += 1 }
        let tabs = Tabs()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Home(tabs: tabs, host: host))
        window.contentView?.layoutSubtreeIfNeeded()
        await until { shown == 1 }
        #expect(await fetcher.ended == 0)
        tabs.hasCard = false
        await until { await fetcher.ended == 1 }
        #expect(await fetcher.asks.count == 1)
    }

    @Test func aCardLetGoWhileItIsMadeStopsReading() async {
        resolve()
        var card: RemoteScreenCard? = RemoteScreenCard()
        weak let released = card
        card?.show(ask(host))
        await until { await fetcher.asks.count == 1 }
        card = nil
        #expect(released == nil)
        await until { await fetcher.ended == 1 }
    }

    @Test func comingBackToACardKeepsItsContentsAndAsksNothing() async throws {
        resolve()
        let card = RemoteScreenCard()
        card.show(ask(host))
        card.show(ask(host))
        await until { card.inline != nil }
        let shown = try #require(card.inline)
        card.show(ask(host))
        #expect(card.inline === shown)
        #expect(await fetcher.asks.count == 1)
    }

    @Test func aCardIsEmptiedAtOnceAndMadeAgainForTheNextPerson() async throws {
        var count = 5
        resolve(count: { count })
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline != nil }
        let before = try #require(card.inline)
        await fetcher.signIn("someone else", token: "other")
        count = 9
        host.personChanged()
        #expect(card.inline == nil)
        #expect(!before.run.isUsable)
        card.show(ask(host))
        await until { card.inline != nil }
        #expect(await fetcher.asks.map(\.facts) == [["count": .int(5)], ["count": .int(9)]])
        #expect(await fetcher.composeTokens == ["token", "other"])
    }

    @Test func aCardShowsItsOwnContentsWhenNobodyIsSignedIn() async throws {
        resolve()
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline != nil }
        await fetcher.signIn(nil, token: nil)
        host.personChanged()
        card.show(ask(host))
        await until { card.inline != nil }
        await until { card.inline?.run.setup.surface?.state == .failed }
        #expect(card.inline?.run.setup.surface?.operations.isEmpty == true)
        #expect(await fetcher.asks.count == 1)
    }

    @Test func aCardThatWasClosedIsNotMadeAgain() async throws {
        resolve()
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline != nil }
        try #require(card.inline).run.nativeClose(.swipe)
        #expect(card.inline == nil)
        var asked = 0
        host.inlineResolver = { _, _ in
            asked += 1
            return nil
        }
        host.personChanged()
        card.show(ask(host))
        await Task.yield()
        #expect(asked == 0)
        #expect(card.inline == nil)
    }

    @Test func aCardWithNothingToShowIsReadAgainOnceWhenItsScreenComesBackForAnotherPerson() async {
        var asked = 0
        host.inlineResolver = { _, _ in
            asked += 1
            return nil
        }
        let tabs = Tabs()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Home(tabs: tabs, host: host))
        window.contentView?.layoutSubtreeIfNeeded()
        await until { asked == 1 }
        host.personChanged()
        for _ in 0..<20 {
            runWebKitOnce()
            await Task.yield()
        }
        #expect(asked == 1)
        window.contentView = nil

        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { asked == 2 }
        await until { !card.isLoading }
        card.hide()
        host.personChanged()
        card.show(ask(host))
        await until { asked == 3 }
        await until { !card.isLoading }
        host.personChanged()
        card.show(ask(host))
        #expect(!card.isLoading)
        #expect(asked == 3)
    }

    @Test func aTabThatComesBackForAnotherPersonReadsItsCardAgain() async {
        var asked = 0
        host.inlineResolver = { _, _ in
            asked += 1
            return nil
        }
        let chosen = Chosen()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TwoTabs(chosen: chosen, host: host))
        window.contentView?.layoutSubtreeIfNeeded()
        await until { asked == 1 }
        chosen.tab = 1
        await until { chosen.isAway }
        host.personChanged()
        for _ in 0..<20 {
            runWebKitOnce()
            await Task.yield()
        }
        #expect(asked == 1)
        chosen.tab = 0
        await until { asked == 2 }
        #expect(asked == 2)
        window.contentView = nil
    }

    @Test func aCardAskedForAPersonTheHostHasNotBeenToldAboutIsMadeForTheNextOne() async {
        resolve()
        let card = RemoteScreenCard()
        let before = ask(host)
        await fetcher.signIn("someone else", token: "other")
        card.show(before)
        await until { host.personTurn == 1 }
        card.show(ask(host))
        host.personChanged()
        await until { card.inline != nil }
        #expect(card.inline?.run.request.personTurn == 1)
        #expect(await fetcher.composeTokens == ["other"])
    }

    @Test func aCardIsMadeAgainWithoutDecidingAgain() async {
        resolve()
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline != nil }
        var decided = 0
        host.inlineResolver = { _, _ in
            decided += 1
            return nil
        }
        host.inlineAgain = { last, _ in
            var next = last
            next.facts = ["count": .int(9)]
            return next
        }
        await fetcher.signIn("someone else", token: "other")
        host.personChanged()
        card.show(ask(host))
        await until { card.inline != nil }
        #expect(decided == 0)
        #expect(await fetcher.asks.map(\.facts) == [["count": .int(5)], ["count": .int(9)]])
    }

    @Test func aCardStillBeingMadeForThePersonBeforeIsNotShown() async {
        resolve()
        let card = RemoteScreenCard()
        card.show(ask(host))
        await fetcher.signIn("someone else", token: "other")
        host.personChanged()
        card.show(ask(host))
        await until { card.inline != nil }
        #expect(card.inline?.run.request.personTurn == 1)
        #expect(await fetcher.composeTokens == ["other"])
    }

    private func scaled(_ scale: Double) -> RemoteScreenEnvironment {
        RemoteScreenEnvironment(textScale: scale, dark: false, reduceMotion: false)
    }

    @Test(arguments: [(0.8, 160.0), (1.0, 160.0), (2.5, 1000.0)])
    func theHighestHeightOfAComposedCardFollowsTheTextSize(_ scale: Double, _ highest: Double) async {
        resolve()
        host.environment = { scaled(scale) }
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline?.height == highest }
        #expect(card.inline?.height == highest)
    }

    @Test func theHeightIsWorkedOutAgainWhenTheTextSizeChanges() async {
        resolve()
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline?.height == 160 }
        host.environment = { scaled(3) }
        host.textSizeChanged()
        await until { card.inline?.height == 1440 }
        #expect(card.inline?.height == 1440)
        host.environment = { scaled(1) }
        host.textSizeChanged()
        #expect(card.inline?.height == 160)
    }

    @Test func aCardWithoutASurfaceKeepsItsHeight() async {
        resolve(surface: false)
        host.environment = { scaled(2) }
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline?.height == 160 }
        host.environment = { scaled(3) }
        host.textSizeChanged()
        #expect(card.inline?.height == 160)
    }

    @Test func theLowestHeightDoesNotFollowTheTextSize() {
        let composed = RemoteScreenSpec(id: "card", sha256: sha, kind: .card, surface: ScreenSurfaceSpec(task: "t", send: []))
        #expect(scaled(2).height(56...160, for: composed) == 56...640)
        #expect(scaled(0.8).height(56...160, for: composed) == 56...160)
    }

    @Test func aCardWithoutASurfaceStaysWhenThePersonChanges() async throws {
        resolve(surface: false)
        let card = RemoteScreenCard()
        card.show(ask(host))
        await until { card.inline != nil }
        let shown = try #require(card.inline)
        host.personChanged()
        card.show(ask(host))
        #expect(card.inline === shown)
        #expect(shown.run.isUsable)
    }
}
#endif
