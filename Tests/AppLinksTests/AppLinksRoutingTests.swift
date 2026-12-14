import Foundation
import Testing
@testable import AppLinks

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [LinkEvent] = []

    func add(_ event: LinkEvent) { lock.withLock { items.append(event) } }
    var events: [LinkEvent] { lock.withLock { items } }
}

struct FakeClipboard: LinkClipboard {
    var webURL: Bool
    func hasWebURL() async -> Bool { webURL }
}

private let routes = AppRoutes(webDomain: "gohobishukan.com", scheme: "gohobi", routes: [
    AppRoute(id: "habit_template", path: "habits/new/{template}", params: ["template": AppRouteParam(type: .enum, values: ["reading", "walking"])]),
    AppRoute(id: "rewards", path: "rewards", needs: [.onboarded]),
    AppRoute(id: "paywall", path: "premium", needs: [.onboarded, .signedIn]),
])

@MainActor
private final class Harness {
    let log = EventLog()
    let storage: MemoryAppLinksStorage
    var opened: [AppRouteDestination] = []
    var starts = 0
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    let links: AppLinks

    init(storage: MemoryAppLinksStorage = MemoryAppLinksStorage(), attribution: AttributionReporter? = nil, clipboard: Bool = false) {
        self.storage = storage
        var startHook: () -> Void = {}
        var nowHook: () -> Date = { Date() }
        let log = self.log
        links = AppLinks(routes: routes, attribution: attribution, storage: storage, clipboard: FakeClipboard(webURL: clipboard),
                         openStart: { startHook() }, record: { log.add($0) }, now: { nowHook() })
        startHook = { [unowned self] in starts += 1 }
        nowHook = { [unowned self] in clock }
        for id in ["habit_template", "rewards", "paywall"] {
            links.register(route: id) { [unowned self] in opened.append($0) }
        }
    }

    func handle(_ text: String) -> Bool { links.handle(url: URL(string: text)!) }

    var names: [String] { log.events.map(\.name) }
}

@MainActor
private func firstLaunchReporter(_ resolver: FakeResolver) -> AttributionReporter {
    AttributionReporter(installID: "i", appVersion: "1.0.0", resolver: resolver, storage: FakeStorage(), appleAds: FakeToken(value: nil),
                        urlGrace: .milliseconds(1), pasteHold: .seconds(5))
}

@Suite @MainActor struct AppLinksRoutingTests {
    @Test func aKnownRouteOpensAtOnceAndIsCounted() {
        let h = Harness()
        #expect(h.handle("https://gohobishukan.com/app/habits/new/reading?c=Ab3dEf7h"))
        #expect(h.opened == [AppRouteDestination(route: "habit_template", params: ["template": "reading"])])
        #expect(h.log.events == [LinkEvent(name: "link_opened", parameters: ["kind": .string("app"), "code": .string("Ab3dEf7h"), "route": .string("habit_template")])])
        #expect(h.links.facts["last_link_route"] == .string("habit_template"))
        #expect(h.links.facts["days_since_link_open"] == .int(0))
    }

    @Test func otherURLsAreLeftToTheApp() {
        let h = Harness()
        #expect(!h.handle("https://gohobishukan.com/l/Ab3dEf7h"))
        #expect(!h.handle("https://example.com/app/rewards"))
        #expect(h.log.events.isEmpty)
    }

    @Test func aRouteThisVersionDoesNotKnowOpensTheStart() {
        let h = Harness()
        #expect(h.handle("https://gohobishukan.com/app/new-screen?c=Ab3dEf7h"))
        #expect(h.opened.isEmpty)
        #expect(h.starts == 1)
        #expect(h.log.events == [LinkEvent(name: "link_opened", parameters: ["kind": .string("app"), "code": .string("Ab3dEf7h"), "unknown_route": .bool(true)])])
    }

    @Test func aRouteWaitsForItsNeedsAndSurvivesARelaunch() {
        let storage = MemoryAppLinksStorage()
        let first = Harness(storage: storage)
        #expect(first.handle("gohobi://app/premium"))
        #expect(first.opened.isEmpty)
        #expect(first.links.pendingDestination == AppRouteDestination(route: "paywall"))

        let second = Harness(storage: storage)
        #expect(second.links.pendingDestination == AppRouteDestination(route: "paywall"))
        second.links.markReady(.onboarded)
        #expect(second.opened.isEmpty)
        second.links.markReady(.signedIn)
        #expect(second.opened == [AppRouteDestination(route: "paywall")])
        #expect(second.links.pendingDestination == nil)
    }

    @Test func daysSinceTheLastLinkCountWholeDays() {
        let h = Harness()
        _ = h.handle("https://gohobishukan.com/app/habits/new/walking")
        h.clock = h.clock.addingTimeInterval(86_400 * 2 + 3_600)
        #expect(h.links.facts["days_since_link_open"] == .int(2))
    }

    @Test func theAttributionDestinationOpensOnceWhenReady() {
        let h = Harness()
        let answer = Attribution(matchedBy: .playInstallReferrer, source: "x_post", medium: "social", code: "Ab3dEf7h",
                                 destination: AppRouteDestination(route: "rewards"))
        h.links.deliver(answer)
        #expect(h.opened.isEmpty)
        #expect(h.names.isEmpty)
        h.links.markReady(.onboarded)
        #expect(h.opened == [AppRouteDestination(route: "rewards")])
        #expect(h.log.events == [LinkEvent(name: "link_opened", parameters: ["kind": .string("deferred"), "code": .string("Ab3dEf7h"), "route": .string("rewards")])])
        #expect(h.links.facts["last_link_channel"] == .string("x_post"))
        h.links.deliver(answer)
        h.links.markReady(.onboarded)
        #expect(h.opened.count == 1)
    }

    @Test func pastingTheLinkOpensItsDestinationAndSendsTheURL() async {
        let resolver = FakeResolver([.decided(Attribution(matchedBy: .pastedURL, source: "x_post", code: "Ab3dEf7h",
                                                          destination: AppRouteDestination(route: "habit_template", params: ["template": "reading"])))])
        let reporter = firstLaunchReporter(resolver)
        let h = Harness(attribution: reporter, clipboard: true)
        #expect(await h.links.canOfferPaste)
        h.links.pasteOffered()
        #expect(reporter.isWaitingForPaste)
        let report = Task { await reporter.reportIfNeeded() }
        h.links.receivePaste("https://gohobishukan.com/app/habits/new/reading?c=Ab3dEf7h")
        let answer = await report.value
        h.links.deliver(answer)
        #expect(resolver.sent.first?.pastedURL == "https://gohobishukan.com/app/habits/new/reading?c=Ab3dEf7h")
        #expect(h.opened == [AppRouteDestination(route: "habit_template", params: ["template": "reading"])])
        #expect(h.names == ["link_paste_offered", "link_paste_tapped", "link_opened"])
        #expect(h.log.events[1].parameters["matched"] == .bool(true))
        #expect(!(await h.links.canOfferPaste))
    }

    @Test func pastingSomethingElseSendsNothing() async {
        let resolver = FakeResolver([.decided(Attribution(matchedBy: .organic, source: "organic"))])
        let reporter = firstLaunchReporter(resolver)
        let h = Harness(attribution: reporter, clipboard: true)
        h.links.pasteOffered()
        let report = Task { await reporter.reportIfNeeded() }
        h.links.receivePaste("https://example.com/somewhere")
        _ = await report.value
        #expect(resolver.sent.first?.pastedURL == nil)
        #expect(h.log.events.last == LinkEvent(name: "link_paste_tapped", parameters: ["matched": .bool(false)]))
        #expect(h.opened.isEmpty)
    }

    @Test func pasteIsNotOfferedWithoutAWebURLOrAfterTheFirstLaunch() async {
        let reporter = firstLaunchReporter(FakeResolver([]))
        #expect(!(await Harness(attribution: reporter, clipboard: false).links.canOfferPaste))
        #expect(!(await Harness(clipboard: true).links.canOfferPaste))
        let offered = MemoryAppLinksStorage()
        let h = Harness(storage: offered, attribution: firstLaunchReporter(FakeResolver([])), clipboard: true)
        h.links.pasteOffered()
        #expect(!(await Harness(storage: offered, attribution: firstLaunchReporter(FakeResolver([])), clipboard: true).links.canOfferPaste))
    }

    @Test func finishingOnboardingStopsWaitingForAPaste() {
        let reporter = firstLaunchReporter(FakeResolver([]))
        let h = Harness(attribution: reporter, clipboard: true)
        h.links.pasteOffered()
        #expect(reporter.isWaitingForPaste)
        h.links.markReady(.onboarded)
        #expect(!reporter.isWaitingForPaste)
    }

    @Test func acquisitionFactsComeFromTheAnswer() async {
        let resolver = FakeResolver([.decided(Attribution(matchedBy: .playInstallReferrer, source: "x_post", medium: "social", campaign: "spring",
                                                          destination: AppRouteDestination(route: "rewards")))])
        let reporter = firstLaunchReporter(resolver)
        let h = Harness(attribution: reporter)
        reporter.releasePaste()
        _ = await reporter.reportIfNeeded()
        #expect(h.links.facts["acq_channel"] == .string("x-post"))
        #expect(h.links.facts["acq_kind"] == .string("social"))
        #expect(h.links.facts["acq_campaign"] == .string("spring"))
        #expect(h.links.facts["acq_matched_by"] == .string("play_referrer"))
        #expect(h.links.facts["acq_route"] == .string("rewards"))
    }
}
