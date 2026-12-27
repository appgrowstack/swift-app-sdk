import AnalyticsCore
import AppEnvironment
import AppGrowStackCore
import AppLinks
import CampaignCore
import Foundation
import RulesCore
import SessionsCore
import SessionsTesting
import SetupAppGrowStack
import Testing

final class SeenEvents: CampaignEventObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []
    var names: [String] { lock.withLock { seen } }

    func observe(_ name: String, _ props: [String: CampaignValue]) {
        lock.withLock { seen.append(name) }
    }
}

final class Tracked: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [any AnalyticsEvent] = []
    var all: [any AnalyticsEvent] { lock.withLock { events } }
    func track(_ event: any AnalyticsEvent) { lock.withLock { events.append(event) } }
}

struct TestEvent: AnalyticsEvent {
    let name: String
    let parameters: [String: AnalyticsValue]
    var kind: EventKind { .outcome }
    var dedup: DedupScope { .always }
}

@MainActor
func setup(environment: AppEnvironment = AppEnvironment(reason: .appStore), stack withStack: Bool = true) -> AppGrowStackSetup {
    let stack = withStack ? AppGrowStack(
        publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "3F2A9C1E-0B7D-4E55-9A10-7C3D2B1A0F99", assignment: { nil }, storefront: { nil }, firstSeenAt: nil,
        app: AppGrowStackApp(version: "3.3.0", build: "1", environment: environment, lang: "ja"),
        storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc")) : nil
    let sessions = AppSessions(sink: RecordingSessionSink(), deviceInfo: {
        SessionDeviceInfo(appVersion: "3.3.0", build: "1", environment: environment, lang: "ja", region: "JP", timeZone: "Asia/Tokyo",
                          osVersion: "26.0", deviceModel: "iPhone", screen: .init(w: 390, h: 844, scale: 3))
    }, store: InMemorySessionStateStore(), clock: FakeSessionClock(), ids: SequenceSessionIDs())
    return AppGrowStackSetup(stack: stack, sessions: sessions)
}

@MainActor
struct AppGrowStackSetupTests {
    @Test func theCampaignRecordTracksTheEventAndRemembersShownCampaigns() {
        let s = setup()
        let tracked = Tracked()
        let record = s.campaignRecord(tracked.track)
        record(CampaignEvent(name: "campaign_shown", parameters: ["campaign": .string("year-one"), "set_version": .int(7),
                                                                  "propensity": .double(0.5)]))
        record(CampaignEvent(name: "campaign_dismissed", parameters: ["campaign": .string("year-one"), "set_version": .int(7)]))
        #expect(tracked.all.map(\.name) == ["campaign_shown", "campaign_dismissed"])
        #expect(tracked.all.first?.parameters["propensity"] == .number(0.5))
        #expect(tracked.all.first?.kind == .impression)
        #expect(tracked.all.last?.kind == .interaction)
        #expect(s.stack?.activity.campaigns.map(\.campaign) == ["year-one"])
        #expect(s.stack?.activity.campaigns.first?.setVersion == 7)
    }

    @Test func theRemoteScreenRecordKeepsOnlyScalarProps() {
        let tracked = Tracked()
        let record = setup().remoteScreenRecord(tracked.track)
        record(RemoteScreenEvent(name: "paywall_shown", props: ["nth": .int(2), "screen": .string("a"), "extra": .null]))
        #expect(tracked.all.first?.parameters == ["nth": .text("2_2"), "screen": .text("a")])
        #expect(tracked.all.first?.kind == .impression)
    }

    @Test(arguments: [(0, "0"), (1, "1_1"), (10, "10_10"), (11, "11_plus"), (40, "11_plus")])
    func thePaywallCountIsSentAsTheBandOfTheCommonCatalog(nth: Int, label: String) {
        let tracked = Tracked()
        setup().remoteScreenRecord(tracked.track)(RemoteScreenEvent(name: "paywall_shown", props: ["nth": .int(nth)]))
        #expect(tracked.all.first?.parameters == ["nth": .text(label)])
    }

    @Test func theTapPassesAppEventsToCampaignsAndActivityButNotTheSDKsOwn() {
        let s = setup()
        let seen = SeenEvents()
        s.connect(seen)
        s.tap.track(TestEvent(name: "habit_checked", parameters: ["count": .count(3)]))
        s.tap.track(TestEvent(name: "campaign_shown", parameters: [:]))
        s.tap.track(TestEvent(name: "screen_action", parameters: [:]))
        #expect(seen.names == ["habit_checked"])
        #expect(s.stack?.activity.events.map(\.name) == ["habit_checked"])
        #expect(s.stack?.activity.events.first?.props["count"] == .int(3))
    }

    @Test func linksOpenedIntoTheAppReachCampaignsButStorePagesDoNot() {
        let s = setup()
        let seen = SeenEvents()
        s.connect(seen)
        s.tap.track(TestEvent(name: "link_opened", parameters: ["kind": .text("store_page")]))
        s.tap.track(TestEvent(name: "link_opened", parameters: ["kind": .text("app"), "route": .text("rewards")]))
        s.tap.track(TestEvent(name: "link_opened", parameters: ["kind": .text("deferred"), "route": .text("rewards")]))
        #expect(seen.names == ["link_opened", "link_opened"])
    }

    @Test func linksTrackTheirEventsAndGiveCampaignFacts() {
        let s = setup(stack: false)
        let tracked = Tracked()
        let routes = AppRoutes(webDomain: "gohobishukan.com", routes: [AppRoute(id: "rewards", path: "rewards")])
        let links = s.links(routes: routes, track: tracked.track, storage: MemoryAppLinksStorage())
        links.register(route: "rewards") { _ in }
        #expect(links.handle(url: URL(string: "https://gohobishukan.com/app/rewards?c=Ab3dEf7h")!))
        #expect(s.links === links)
        #expect(tracked.all.map(\.name) == ["link_opened"])
        #expect(tracked.all.first?.parameters == ["kind": .text("app"), "code": .text("Ab3dEf7h"), "route": .text("rewards")])
        #expect(links.campaignFacts["last_link_route"] == .string("rewards"))
    }

    @Test func attributionIsOnlyForStoreBuildsWithAKey() {
        #expect(setup().attribution != nil)
        #expect(setup(environment: AppEnvironment(reason: .testFlight)).attribution == nil)
        #expect(setup(stack: false).attribution == nil)
        #expect(setup(stack: false).stack == nil)
    }

    @Test func startRunsOnce() {
        let s = setup(stack: false)
        #expect(!s.started)
        s.start()
        s.start()
        #expect(s.started)
    }

    @Test func noKeyMeansNoStack() {
        let s = AppGrowStackSetup(installID: "3F2A9C1E-0B7D-4E55-9A10-7C3D2B1A0F99", uid: { nil }, publicKey: nil, signingKeys: [],
                                  environment: AppEnvironment(reason: .simulator))
        #expect(s.stack == nil)
        #expect(s.attribution == nil)
    }
}
