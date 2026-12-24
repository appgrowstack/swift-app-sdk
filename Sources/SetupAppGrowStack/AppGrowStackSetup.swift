import AnalyticsCore
import AppEnvironment
import AppGrowStackCore
import AppLinks
import CampaignCore
import ConfigAppGrowStack
import Foundation
import LinksAppGrowStack
import RulesCore
import SessionsAppGrowStack
import SessionsCore
#if canImport(UIKit)
import SessionsCapture
#endif

@MainActor
public final class AppGrowStackSetup {
    public let stack: AppGrowStack?
    public let sessions: AppSessions
    public let tap: AppGrowStackEventTap
    public let attribution: AttributionReporter?
    public let noCaptureScreens: Set<String>
    public private(set) var started = false
    public private(set) weak var links: AppLinks?
    #if canImport(UIKit)
    public let capture: SessionCapture
    public let replay: SessionReplayRecorder?
    public let live: SessionLiveStream?
    #endif

    public convenience init(installID: String, uid: @escaping @MainActor () -> String?,
                            publicKey: String? = AppGrowStack.publicKey(), signingKeys: [SigningKey], server: AppGrowStackServer = .production,
                            environment: AppEnvironment = .current, noCaptureScreens: Set<String> = []) {
        let stack = publicKey.map {
            AppGrowStack(publicKey: $0, signingKeys: signingKeys, server: server, installID: installID, assignment: { await .resolve(installID: installID) },
                         app: AppGrowStackApp.current(environment: environment))
        }
        let sink: any SessionSink = stack?.sessionSink() ?? FileSessionSink()
        let sessions = AppSessions(sink: sink, deviceInfo: Self.deviceInfo(environment: environment, uid: uid, installID: installID))
        self.init(stack: stack, sessions: sessions, noCaptureScreens: noCaptureScreens)
    }

    public init(stack: AppGrowStack?, sessions: AppSessions, noCaptureScreens: Set<String> = []) {
        self.stack = stack
        self.sessions = sessions
        self.noCaptureScreens = noCaptureScreens
        let tap = AppGrowStackEventTap()
        tap.connect(sessions: sessions)
        self.tap = tap
        attribution = stack?.attributionReporter()
        #if canImport(UIKit)
        capture = SessionCapture(sessions: sessions)
        replay = stack.map { SessionReplayRecorder(sessions: sessions, sink: $0.sessionReplaySink()) }
        live = stack.map { SessionLiveStream(sessions: sessions, connector: $0.sessionLiveConnector()) }
        #endif
    }

    public var sessionEventProps: [String: String] { tap.sessionEventProps }

    public func connect(_ campaigns: any CampaignEventObserving) {
        tap.connect(campaigns, activity: stack?.activity)
    }

    public func campaignRecord(_ track: @escaping @Sendable (any AnalyticsEvent) -> Void) -> @Sendable (CampaignEvent) -> Void {
        let activity = stack?.activity
        return { event in
            track(CampaignAnalyticsEvent(event))
            activity?.recordShown(event)
        }
    }

    public func remoteScreenRecord(_ track: @escaping @Sendable (any AnalyticsEvent) -> Void) -> @Sendable (RemoteScreenEvent) -> Void {
        { track(RemoteScreenAnalyticsEvent($0)) }
    }

    public func start() {
        guard !started else { return }
        started = true
        #if canImport(UIKit)
        capture.start()
        if let replay { capture.startReplay(replay, live: live, configuration: .init(noCaptureScreens: noCaptureScreens)) }
        #endif
        if let attribution { Task { await report(attribution) } }
    }

    public func refresh() async {
        guard started, let attribution else { return }
        await report(attribution)
    }

    public func noteOpenedURL(_ url: URL) {
        attribution?.noteOpenedURL(url)
    }

    public func links(routes: AppRoutes, track: @escaping @Sendable (any AnalyticsEvent) -> Void,
                      storage: any AppLinksStorage = UserDefaultsAppLinksStorage(),
                      openStart: @escaping @MainActor () -> Void = {}) -> AppLinks {
        let links = AppLinks(routes: routes, attribution: attribution, storage: storage, openStart: openStart,
                             record: { track(LinkAnalyticsEvent($0)) })
        self.links = links
        return links
    }

    private func report(_ attribution: AttributionReporter) async {
        let answer = await attribution.reportIfNeeded()
        links?.deliver(answer)
    }

    static func deviceInfo(environment: AppEnvironment, uid: @escaping @MainActor () -> String?, installID: String)
        -> @MainActor () -> SessionDeviceInfo {
        {
            #if canImport(UIKit)
            SessionDeviceInfo.current(environment: environment, uid: uid(), installID: installID)
            #else
            let app = AppGrowStackApp.current(environment: environment)
            return SessionDeviceInfo(installID: installID, uid: uid(), platform: .ios, appVersion: app.version, build: app.build,
                                     environment: environment, lang: app.lang, region: app.region ?? "", timeZone: TimeZone.current.identifier,
                                     osVersion: "", deviceModel: "", screen: .init(w: 0, h: 0, scale: 1))
            #endif
        }
    }
}
