import Foundation
import Observation
import RulesCore
#if canImport(UIKit)
import UIKit
#endif

@MainActor
@Observable
public final class CampaignEngine: CampaignEventObserving {
    public private(set) var presenting: CampaignPresentation?
    public var isPresenting: Bool { presenting != nil }
    @ObservationIgnored public var isBusy: @MainActor () -> Bool

    @ObservationIgnored public let registry: CampaignRegistry
    @ObservationIgnored public private(set) var set: CampaignSet?
    @ObservationIgnored public var preview: CampaignPreview = .none
    @ObservationIgnored public var presentScreen: (@MainActor (CampaignScreenChoice) async -> Void)?

    public nonisolated static let sessionStarted = "session_started"
    public nonisolated static let screenViewed = "screen_viewed"
    public nonisolated static let sessionGapSeconds: TimeInterval = 30 * 60
    nonisolated static let fetchWaitMs = 1000

    @ObservationIgnored private let fetcher: any CampaignSetFetching
    @ObservationIgnored private let storage: any CampaignStorage
    @ObservationIgnored private let context: CampaignContext
    @ObservationIgnored private let person: @MainActor () -> String
    @ObservationIgnored private let assignmentID: @MainActor () -> String?
    @ObservationIgnored private let isInternalDevice: @MainActor () -> Bool
    @ObservationIgnored private let segments: @MainActor () -> Set<String>
    @ObservationIgnored private let deviceFacts: @MainActor () -> [String: CampaignValue]
    @ObservationIgnored private let params: CampaignParams
    var signingKeys: [SigningKey] { fetcher.signingKeys }
    @ObservationIgnored private let facts: [String: CampaignFact]
    @ObservationIgnored private let actions: [String: CampaignAction]
    @ObservationIgnored private let decoders: [String: @Sendable (CampaignPresentation) -> Bool]
    @ObservationIgnored private let link: @MainActor (URL) -> Void
    @ObservationIgnored private let record: @Sendable (CampaignEvent) -> Void
    @ObservationIgnored private let texts: @Sendable (String) -> String?
    @ObservationIgnored private let clock: any CampaignClock
    @ObservationIgnored private let imageCache: CampaignImageCache
    @ObservationIgnored private let launchedAt: Date

    @ObservationIgnored private var state: CampaignStoredState?
    @ObservationIgnored private var sessionShown = 0
    @ObservationIgnored private var waiting: Waiting?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var launchFetch: Task<Void, Never>?
    @ObservationIgnored private var pendingUpdate: CampaignObservedEvent?
    @ObservationIgnored private var launchEvents: [CampaignObservedEvent] = []
    @ObservationIgnored private var lastLoad: LoadReport?
    @ObservationIgnored private var currentScreen: String?
    @ObservationIgnored private var screenChanges = 0
    @ObservationIgnored private var backgroundings = 0
    @ObservationIgnored private var popupBeforeLast: Date?
    @ObservationIgnored private var showingScreen = false

    private struct LoadReport: Equatable {
        let version: Int
        let result: CampaignsLoadResult
    }

    private struct Waiting {
        let token: UUID
        let campaign: Campaign
        let trigger: String
    }

    public init(
        fetcher: any CampaignSetFetching,
        storage: any CampaignStorage = .applicationSupport,
        context: CampaignContext,
        person: @escaping @MainActor () -> String,
        assignmentID: @escaping @MainActor () -> String? = { nil },
        isInternalDevice: @escaping @MainActor () -> Bool = { false },
        segments: @escaping @MainActor () -> Set<String> = { [] },
        deviceFacts: @escaping @MainActor () -> [String: CampaignValue] = { [:] },
        params: CampaignParams = .none,
        placements: [any CampaignPlacement.Type],
        facts: [CampaignFact] = [],
        actions: [CampaignAction] = [],
        assets: Set<String> = [],
        link: @escaping @MainActor (URL) -> Void = { _ in },
        record: @escaping @Sendable (CampaignEvent) -> Void,
        texts: @escaping @Sendable (String) -> String? = CampaignEngine.bundleTexts,
        isBusy: @escaping @MainActor () -> Bool = { false },
        clock: any CampaignClock = SystemCampaignClock(),
        images: any CampaignImagePrefetching = URLSessionImagePrefetcher()
    ) {
        self.fetcher = fetcher
        self.storage = storage
        self.context = context
        self.person = person
        self.assignmentID = assignmentID
        self.isInternalDevice = isInternalDevice
        self.segments = segments
        self.deviceFacts = deviceFacts
        self.params = params
        self.facts = Dictionary(facts.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        self.actions = Dictionary(actions.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        self.decoders = Dictionary(placements.map { ($0.name, Self.decoder(for: $0)) }, uniquingKeysWith: { _, last in last })
        self.link = link
        self.record = record
        self.texts = texts
        self.isBusy = isBusy
        self.clock = clock
        self.imageCache = CampaignImageCache(images: images)
        self.launchedAt = clock.now
        self.registry = CampaignRegistry(
            placements: placements.map { CampaignPlacementSpec($0) },
            actions: Dictionary(actions.map { ($0.name, $0.arguments) }, uniquingKeysWith: { _, last in last }),
            facts: Dictionary(facts.map { ($0.name, .init(type: $0.type, source: $0.source)) }, uniquingKeysWith: { _, last in last }),
            assets: assets
        )
        #if canImport(UIKit)
        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.enteredBackground() }
        }
        _ = center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.enteredForeground() }
        }
        #endif
    }

    public nonisolated static let bundleTexts: @Sendable (String) -> String? = { key in
        let text = Bundle.main.localizedString(forKey: key, value: "\u{0}", table: nil)
        return text == "\u{0}" ? nil : text
    }

    private static func decoder(for placement: any CampaignPlacement.Type) -> @Sendable (CampaignPresentation) -> Bool {
        func check<P: CampaignPlacement>(_: P.Type) -> @Sendable (CampaignPresentation) -> Bool {
            { (try? $0.values(as: P.Values.self)) != nil }
        }
        return check(placement)
    }

    public func refresh() async {
        await prepare()
        if let refreshing { return await refreshing.value }
        let task = Task { @MainActor in await self.fetchOnce() }
        refreshing = task
        if launchFetch == nil { launchFetch = task }
        await task.value
        refreshing = nil
        if let update = pendingUpdate {
            pendingUpdate = nil
            Task { @MainActor in await self.decide(update) }
        }
    }

    private func fetchOnce() async {
        guard let asked = state else { return }
        let result: CampaignFetchResult
        do {
            result = try await fetcher.fetch(etag: set == nil ? nil : asked.etag)
        } catch {
            reportLoad(set == nil ? .none : .cached)
            return
        }
        let received = received(result)
        if let received, received.isSigned, case .loaded = received.read { await storage.saveSet(received.data) }
        guard var state = self.state else { return }
        var fresh: CampaignSet?
        let load: CampaignsLoadResult
        switch received?.read {
        case nil:
            guard set != nil else {
                reportLoad(.none)
                return
            }
            state.fetchedAt = clock.now
            load = .notModified
        case .loaded(let loaded, let rejections)?:
            for rejection in rejections {
                report(.rejected(rejection.campaign, version: loaded.version, reason: rejection.reason), into: &state)
            }
            set = loaded
            fresh = loaded
            state.etag = received?.isSigned == true ? received?.etag : nil
            state.fetchedAt = clock.now
            state.staleReportedVersion = nil
            load = .fetched
        case .unusable(let version, let reason)?:
            report(.rejected("_set", version: version, reason: reason), into: &state)
            load = set == nil ? .none : .cached
        }
        self.state = state
        await storage.saveState(state)
        reportLoad(load)
        if let fresh { await imageCache.prefetch(fresh) }
    }

    private struct ReceivedSet {
        let data: Data
        let etag: String?
        let isSigned: Bool
        let read: CampaignSetLoader.Result
    }

    private func received(_ result: CampaignFetchResult) -> ReceivedSet? {
        switch result {
        case .notModified:
            return nil
        case .fetched(let data, let etag):
            let isSigned = SetSignature.verify(data, keys: signingKeys)
            return ReceivedSet(data: data, etag: etag, isSigned: isSigned, read: isSigned
                ? CampaignSetLoader.load(data, registry: registry)
                : .unusable(version: JSONValue.parse(data)?.object?["version"]?.int ?? 0, reason: .badSignature))
        case .bundled(let data, let etag):
            return ReceivedSet(data: data, etag: etag, isSigned: SetSignature.verify(data, keys: signingKeys),
                               read: CampaignSetLoader.load(data, registry: registry))
        }
    }

    private func reportLoad(_ result: CampaignsLoadResult) {
        let version = result == .none ? 0 : set?.version ?? 0
        let report = LoadReport(version: version, result: result)
        guard report != lastLoad else { return }
        lastLoad = report
        let fetchedAt = result == .none ? nil : state?.fetchedAt
        let age = fetchedAt.map { max(0, Int(clock.now.timeIntervalSince($0))) } ?? 0
        record(.loaded(version: version, result: result, ageSeconds: age))
    }

    private func prepare() async {
        if state != nil { return }
        if let preparing { return await preparing.value }
        let task = Task { @MainActor in
            let stored = await storage.loadState()
            if let data = await storage.loadSet(), SetSignature.verify(data, keys: signingKeys),
               case .loaded(let loaded, _) = CampaignSetLoader.load(data, registry: registry) {
                set = loaded
            }
            let start = CampaignLaunch.start(stored: stored, context: context, now: clock.now)
            if let last = start.updatedFrom {
                let current = context.appVersion
                record(.appUpdated(from: last, to: current))
                pendingUpdate = CampaignObservedEvent(name: "app_updated", props: [
                    "from_version": .string(last), "to_version": .string(current),
                ])
            }
            var state = start.state
            let session = Self.beginSession(&state, cold: true, now: clock.now)
            self.state = state
            await storage.saveState(state)
            record(session)
            if let set { await imageCache.prefetch(set) }
        }
        preparing = task
        await task.value
    }

    public nonisolated func observe(_ name: String, _ props: [String: CampaignValue]) {
        let event = CampaignObservedEvent(name: name, props: props)
        Task { @MainActor in await self.receive(event) }
    }

    public func receive(_ event: CampaignObservedEvent) async {
        guard Self.accepts(event.name) else { return }
        if event.name == Self.screenViewed, case .string(let screen)? = event.props["screen"], screen != currentScreen {
            currentScreen = screen
            screenChanges += 1
        }
        let earlier = launchEvents
        if set.map({ CampaignRules.remembersInLaunch($0, event) }) ?? true { launchEvents.append(event) }
        await prepare()
        let fetch = firstFetch()
        if !hasUsableSet { await fetch.value }
        await decide(event, earlier: earlier)
    }

    private var hasUsableSet: Bool {
        guard let set, let fetchedAt = state?.fetchedAt else { return false }
        return clock.now.timeIntervalSince(fetchedAt) <= set.policy.cacheHours * 3600
    }

    private func firstFetch() -> Task<Void, Never> {
        if let launchFetch { return launchFetch }
        let task = Task { @MainActor in await self.refresh() }
        launchFetch = task
        return task
    }

    private func waitForUsableSet(_ fetch: Task<Void, Never>?) async {
        guard !hasUsableSet, let fetch else { return }
        await BoundedWait.finished(within: Self.fetchWaitMs, clock: SystemRemoteScreenClock()) { await fetch.value }
    }

    nonisolated static func accepts(_ name: String) -> Bool {
        !name.hasPrefix("campaign") && !name.hasPrefix("survey_") && name != "app_updated"
    }

    private func decide(_ event: CampaignObservedEvent, earlier: [CampaignObservedEvent]? = nil) async {
        guard let state, let set, state.fetchedAt != nil else { return }
        let now = clock.now
        let internalDevice = isInternalDevice()
        let input = makeInput(set: set, state: state, now: now, event: event, internalDevice: internalDevice,
                              launchEvents: earlier ?? launchEvents)
        let facts = self.facts
        let decision = await CampaignRules.decide(input) { name in
            guard let fact = facts[name] else { return nil }
            return try? await fact.read()
        }

        await absorb(decision.records, eligible: decision.eligible, set: set, now: now, internalDevice: internalDevice,
                     counted: event, notReady: decision.notReadyReported)

        guard let selection = decision.shown else { return }
        await waitAndShow(selection, event: event)
    }

    private func absorb(_ records: [CampaignEvent], eligible: [CampaignDecision.Eligible], set: CampaignSet, now: Date,
                        internalDevice: Bool, counted: CampaignObservedEvent? = nil, notReady: [String] = []) async {
        guard var state = self.state else { return }
        if let counted {
            state.history.counts = CampaignCounts.updated(state.history.counts, set: set, registry: registry, event: counted, now: now,
                                                          firstSeenAt: state.firstSeenAt, timeZone: context.timeZone, reported: notReady)
        }
        for event in records {
            if event.name == "campaigns_stale" {
                guard state.staleReportedVersion != set.version else { continue }
                state.staleReportedVersion = set.version
                record(event)
            } else {
                report(event, into: &state)
            }
        }
        for item in eligible {
            if !internalDevice, state.sides[item.campaign] == nil { state.sides[item.campaign] = item.side }
            if item.side == .holdout {
                state.history.campaigns[item.campaign, default: CampaignRecord()].count(at: now, appVersion: context.appVersion)
            }
        }
        self.state = state
        await storage.saveState(state)
    }


    public func decideScreen(placement: String, facts: [String: CampaignValue] = [:]) async -> CampaignScreenDecision {
        await decideScreen(placement: placement, facts: facts, signal: [:])
    }

    public func decideScreen(placement: String, facts: [String: CampaignValue] = [:], signal: [String: CampaignValue]) async -> CampaignScreenDecision {
        await prepare()
        await waitForUsableSet(firstFetch())
        guard let state, let set, state.fetchedAt != nil else { return .none }
        let now = clock.now
        let internalDevice = isInternalDevice()
        var input = makeInput(set: set, state: state, now: now,
                              event: CampaignObservedEvent(name: placement, props: facts.merging(signal) { $1 }),
                              internalDevice: internalDevice, launchEvents: launchEvents)
        if CampaignDeclineSignal.followUpPlacements.contains(placement) { input.history.lastPopupAt = popupBeforeLast }
        let registered = self.facts
        let ruling = await CampaignRules.decideScreen(input, placement: placement) { name in
            if let value = facts[name] { return value }
            guard let fact = registered[name] else { return nil }
            return try? await fact.read()
        }
        await absorb(ruling.records, eligible: ruling.eligible, set: set, now: now, internalDevice: internalDevice)
        return ruling.decision
    }

    public func peekScreen(placement: String, facts: [String: CampaignValue] = [:], signal: [String: CampaignValue] = [:]) async
        -> CampaignScreenDecision {
        await prepare()
        await waitForUsableSet(launchFetch)
        guard let state, let set, state.fetchedAt != nil else { return .none }
        var input = makeInput(set: set, state: state, now: clock.now, event: CampaignObservedEvent(name: placement, props: facts.merging(signal) { $1 }),
                              internalDevice: isInternalDevice(), launchEvents: launchEvents)
        if CampaignDeclineSignal.followUpPlacements.contains(placement) { input.history.lastPopupAt = popupBeforeLast }
        let registered = self.facts
        return await CampaignRules.decideScreen(input, placement: placement) { name in
            if let value = facts[name] { return value }
            guard let fact = registered[name] else { return nil }
            return try? await fact.read()
        }.decision
    }

    public func screenShown(_ choice: CampaignScreenChoice) async {
        for key in choice.params { params.expose(key) }
        guard var state else { return }
        let now = clock.now
        if CampaignRules.opensBySDK(choice.placement) {
            sessionShown += 1
            state.history.shownAt = state.history.shownAt.filter { now.timeIntervalSince($0) < 2 * 86400 } + [now]
        }
        state.history.campaigns[choice.campaign, default: CampaignRecord()].count(at: now, appVersion: context.appVersion)
        if choice.screen.isPopup { notePopup(&state, at: now) }
        record(.init(name: "campaign_shown", parameters: [
            "campaign": .string(choice.campaign), "set_version": .int(choice.setVersion), "trigger": .string(choice.trigger),
            "placement": .string(choice.placement),
        ]))
        self.state = state
        await storage.saveState(state)
    }

    public func screenPresented(_ choice: CampaignScreenChoice, _ presented: CampaignScreenPresented) {
        record(.presented(choice, presented))
    }

    public func screenFinished(_ choice: CampaignScreenChoice, purchased: Bool) async {
        await screenFinished(choice, closedBy: purchased ? .purchased : .closeButton)
    }

    public func screenFinished(_ choice: CampaignScreenChoice, closedBy how: RemoteScreenCloseHow) async {
        guard var state else { return }
        let base: [String: CampaignValue] = [
            "campaign": .string(choice.campaign), "set_version": .int(choice.setVersion), "trigger": .string(choice.trigger),
        ]
        if let via = CampaignDismissal(closedBy: how) {
            record(.init(name: "campaign_dismissed", parameters: base.merging(["via": .string(via.rawValue)]) { $1 }))
            state.history.campaigns[choice.campaign, default: CampaignRecord()].dismissedAt = clock.now
        } else {
            record(.init(name: "campaign_action_completed", parameters: base.merging([
                "action": "purchase", "result": .string(CampaignActionResult.completed.rawValue),
            ]) { $1 }))
            state.history.campaigns[choice.campaign, default: CampaignRecord()].actionCompletedAt = clock.now
        }
        self.state = state
        await storage.saveState(state)
    }

    public func paywallClosed(_ close: CampaignPaywallClose) async -> CampaignDeclineSignal? {
        guard let signal = close.signal else { return nil }
        await prepare()
        record(signal.event)
        guard var state else { return signal }
        state.paywallDeclines += 1
        self.state = state
        await storage.saveState(state)
        return signal
    }

    public func forcedScreen(placement: String, campaign id: String? = nil) async -> CampaignScreenChoice? {
        await prepare()
        await waitForUsableSet(launchFetch)
        guard let set else { return nil }
        let candidates = set.campaigns
            .filter { $0.type == .screen && $0.status == "active" && $0.placements.contains(placement) && (id == nil || $0.id == id) }
            .sorted(by: CampaignRules.ranksBefore)
        for campaign in candidates {
            guard let ref = campaign.screen, let (screen, params) = CampaignRules.screen(ref, set: set, params: params) else { continue }
            return CampaignScreenChoice(campaign: campaign.id, screen: screen, setVersion: set.version, placement: placement, params: params,
                                        paywall: campaign.paywall, flow: campaign.flow)
        }
        return nil
    }

    public var campaignParams: CampaignParams { params }

    public var paywallDeclines: Int { state?.paywallDeclines ?? 0 }

    public var sessionNumber: Int { state?.sessionNumber ?? 0 }

    public func enteredBackground() async {
        backgroundings += 1
        guard var state else { return }
        state.backgroundedAt = clock.now
        self.state = state
        await storage.saveState(state)
    }

    public func enteredForeground() async {
        guard var state, let last = state.backgroundedAt else { return }
        let now = clock.now
        var session: CampaignEvent?
        if now.timeIntervalSince(last) >= Self.sessionGapSeconds {
            session = Self.beginSession(&state, cold: false, now: now)
            sessionShown = 0
        } else {
            state.backgroundedAt = nil
        }
        self.state = state
        await storage.saveState(state)
        if let session { record(session) }
    }

    static func beginSession(_ state: inout CampaignStoredState, cold: Bool, now: Date) -> CampaignEvent {
        state.sessionNumber += 1
        var parameters: [String: CampaignValue] = ["cold": .bool(cold), "session_number": .int(state.sessionNumber)]
        if state.sessionNumber > 1, let last = state.backgroundedAt {
            parameters["minutes_since_last"] = .int(max(0, Int(now.timeIntervalSince(last) / 60)))
        }
        state.backgroundedAt = nil
        return CampaignEvent(name: sessionStarted, parameters: parameters)
    }

    private func notePopup(_ state: inout CampaignStoredState, at now: Date) {
        popupBeforeLast = state.history.lastPopupAt
        state.history.lastPopupAt = now
    }

    private func makeInput(set: CampaignSet, state: CampaignStoredState, now: Date, event: CampaignObservedEvent,
                           internalDevice: Bool, launchEvents: [CampaignObservedEvent]) -> CampaignDecisionInput {
        CampaignDecisionInput(
            set: set, registry: registry, fetchedAt: state.fetchedAt ?? .distantPast, now: now, context: context,
            internalDevice: internalDevice, person: person(), assignmentID: assignmentID(),
            daysSinceFirstSeen: Self.days(from: state.firstSeenAt, to: now, in: context.timeZone),
            sessionSeconds: max(0, Int(now.timeIntervalSince(launchedAt))),
            history: state.history, sessionShown: sessionShown,
            launchEvents: launchEvents.filter { CampaignRules.remembersInLaunch(set, $0) }, event: event, texts: texts,
            imagesReady: imageCache.ready, sides: state.sides, segments: segments(), params: params, preview: preview,
            deviceFacts: deviceFacts()
        )
    }

    private func report(_ event: CampaignEvent, into state: inout CampaignStoredState) {
        if event.name == "campaign_rejected" {
            let key = ["campaign", "set_version", "reason"].map { event.parameters[$0]?.description ?? "" }.joined(separator: "|")
            guard state.reportedRejections.insert(key).inserted else { return }
        }
        if event.name == "campaign_skipped", let reason = event.parameters["reason"]?.description,
           CampaignSkipReason(rawValue: reason)?.isProductLimit == true {
            let key = "limited|\(event.parameters["campaign"]?.description ?? "")"
            guard state.reportedRejections.insert(key).inserted else { return }
        }
        record(event)
    }

    private func waitAndShow(_ selection: CampaignDecision.Selection, event: CampaignObservedEvent) async {
        let campaign = selection.campaign
        if let current = waiting {
            let version = set?.version ?? 0
            if CampaignRules.ranksBefore(campaign, current.campaign) {
                record(.skipped(current.campaign.id, version: version, trigger: current.trigger, reason: .lowerPriority))
            } else {
                record(.skipped(campaign.id, version: version, trigger: selection.trigger, reason: .lowerPriority))
                return
            }
        }
        let token = UUID()
        waiting = Waiting(token: token, campaign: campaign, trigger: selection.trigger)
        if selection.delaySeconds > 0 {
            let screens = screenChanges
            let backgrounds = backgroundings
            try? await clock.sleep(seconds: Double(selection.delaySeconds))
            guard waiting?.token == token else { return }
            if screenChanges != screens || backgroundings != backgrounds {
                waiting = nil
                record(.skipped(campaign.id, version: set?.version ?? 0, trigger: selection.trigger, reason: .movedOn))
                return
            }
        }
        let deadline = clock.now.addingTimeInterval(Double(selection.waitSeconds))
        while isBusy() || presenting != nil || showingScreen {
            if clock.now >= deadline {
                if waiting?.token == token {
                    waiting = nil
                    record(.skipped(campaign.id, version: set?.version ?? 0, trigger: selection.trigger, reason: .busy))
                }
                return
            }
            try? await clock.sleep(seconds: 0.25)
            guard waiting?.token == token else { return }
        }
        guard waiting?.token == token else { return }
        waiting = nil

        guard let set, let state else { return }
        let recheck = CampaignRules.recheck(selection, makeInput(
            set: set, state: state, now: clock.now, event: event, internalDevice: isInternalDevice(),
            launchEvents: launchEvents
        ))
        recheck.records.forEach(record)
        guard let shown = recheck.shown else { return }
        if let screen = shown.screen {
            await showScreen(shown, screen: screen, setVersion: set.version)
        } else {
            await show(shown, setVersion: set.version, event: event)
        }
    }

    private func showScreen(_ selection: CampaignDecision.Selection, screen: CampaignScreen, setVersion: Int) async {
        guard let presentScreen else { return }
        let choice = CampaignScreenChoice(campaign: selection.campaign.id, screen: screen, setVersion: setVersion,
                                          placement: CampaignRules.onEvent, params: selection.params, trigger: selection.trigger,
                                          paywall: selection.campaign.paywall, flow: selection.campaign.flow)
        showingScreen = true
        await presentScreen(choice)
        showingScreen = false
    }

    private func show(_ selection: CampaignDecision.Selection, setVersion: Int, event: CampaignObservedEvent) async {
        let campaign = selection.campaign
        let kind = registry.placements[campaign.placement]?.kind ?? .modal
        let presentation = CampaignPresentation(
            id: UUID(), campaign: campaign.id, setVersion: setVersion, trigger: selection.trigger,
            placement: campaign.placement, values: selection.values, event: event, onTap: campaign.onTap
        )
        guard var state else { return }
        if let decodes = decoders[campaign.placement], !decodes(presentation) {
            report(.rejected(campaign.id, version: setVersion, reason: .typeMismatch), into: &state)
            self.state = state
            await storage.saveState(state)
            return
        }

        let now = clock.now
        for key in selection.params { params.expose(key) }
        if kind != .system { presenting = presentation }
        sessionShown += 1
        state.history.campaigns[campaign.id, default: CampaignRecord()].count(at: now, appVersion: context.appVersion)
        state.history.shownAt = state.history.shownAt.filter { now.timeIntervalSince($0) < 2 * 86400 } + [now]
        notePopup(&state, at: now)
        record(.init(name: "campaign_shown", parameters: Self.parameters(of: presentation).merging([
            "placement": .string(campaign.placement),
        ]) { $1 }))
        self.state = state
        await storage.saveState(state)
        if kind == .system { await complete(presentation, tapped: false) }
    }

    public func tap(_ presentation: CampaignPresentation) async {
        guard presenting?.id == presentation.id else { return }
        presenting = nil
        await complete(presentation, tapped: true)
    }

    private func complete(_ presentation: CampaignPresentation, tapped: Bool) async {
        let base = Self.parameters(of: presentation)
        let actionName: String
        let result: CampaignActionResult
        var target: CampaignTarget?
        switch presentation.onTap {
        case .link(let url):
            if tapped { record(.init(name: "campaign_tapped", parameters: base.merging(["target": "link"]) { $1 })) }
            link(url)
            actionName = "link"
            result = .completed
        case .none:
            actionName = "none"
            result = .completed
        case .action(let name, let arguments):
            if tapped { record(.init(name: "campaign_tapped", parameters: base.merging(["target": "action"]) { $1 })) }
            actionName = name
            if case .string(let id)? = arguments["target"] { target = set?.targets[id] }
            if let action = actions[name] {
                result = await action.run(CampaignActionRequest(
                    campaign: presentation.campaign, setVersion: presentation.setVersion,
                    trigger: presentation.trigger, event: presentation.event, arguments: arguments, target: target
                ))
            } else {
                result = .failed
            }
        }
        record(.init(name: "campaign_action_completed", parameters: base.merging([
            "action": .string(actionName), "result": .string(result.rawValue),
        ]) { $1 }))
        guard result == .completed else { return }
        if actionName == CampaignAction.openStorePageName, let target {
            record(.init(name: "link_opened", parameters: [
                "kind": "store_page", "target": .string(target.id), "campaign": .string(presentation.campaign),
            ]))
        }
        guard var state else { return }
        state.history.campaigns[presentation.campaign, default: CampaignRecord()].actionCompletedAt = clock.now
        self.state = state
        await storage.saveState(state)
    }

    public func answer(_ presentation: CampaignPresentation, choice: String) async {
        guard presenting?.id == presentation.id, Self.isChoice(choice, of: presentation.values) else { return }
        presenting = nil
        record(.init(name: "survey_answered", parameters: [
            "campaign": .string(presentation.campaign), "set_version": .int(presentation.setVersion),
            "choice": .string(choice),
        ]))
        await complete(presentation, tapped: true)
    }

    nonisolated static func parameters(of presentation: CampaignPresentation) -> [String: CampaignValue] {
        [
            "campaign": .string(presentation.campaign), "set_version": .int(presentation.setVersion),
            "trigger": .string(presentation.trigger),
        ]
    }

    nonisolated static func isChoice(_ choice: String, of values: [String: CampaignResolvedValue]) -> Bool {
        if case .int(let scale)? = values["scale"] {
            guard let n = Int(choice), String(n) == choice else { return false }
            return (0...max(0, scale)).contains(n)
        }
        guard choice.hasPrefix("choice_"), let n = Int(choice.dropFirst(7)), (1...6).contains(n) else { return false }
        return values[choice] != nil
    }

    public func dismiss(_ presentation: CampaignPresentation, via: CampaignDismissal) async {
        guard presenting?.id == presentation.id else { return }
        presenting = nil
        record(.init(name: "campaign_dismissed", parameters: Self.parameters(of: presentation).merging([
            "via": .string(via.rawValue),
        ]) { $1 }))
        guard var state else { return }
        state.history.campaigns[presentation.campaign, default: CampaignRecord()].dismissedAt = clock.now
        self.state = state
        await storage.saveState(state)
    }

    public func offer<P: CampaignPlacement>(_ placement: P.Type) -> CampaignOffer<P>? {
        guard let presentation = presenting, presentation.placement == P.name,
              let values = try? presentation.values(as: P.Values.self) else { return nil }
        return CampaignOffer(
            presentation: presentation, values: values,
            tap: { [weak self] in Task { await self?.tap(presentation) } },
            answer: { [weak self] choice in Task { await self?.answer(presentation, choice: choice) } },
            dismiss: { [weak self] via in Task { await self?.dismiss(presentation, via: via) } }
        )
    }

    @discardableResult
    public func presentForDebug(campaign id: String) async -> Bool {
        await prepare()
        guard let set, let state, let campaign = set.campaigns.first(where: { $0.id == id }) else { return false }
        var input = makeInput(set: set, state: state, now: clock.now, event: CampaignObservedEvent(name: "debug"),
                              internalDevice: true, launchEvents: [])
        input.history = .init()
        guard case .success(let (values, _)) = CampaignRules.resolveValues(campaign, input) else { return false }
        let presentation = CampaignPresentation(
            id: UUID(), campaign: campaign.id, setVersion: set.version, trigger: "debug",
            placement: campaign.placement, values: values, event: input.event, onTap: campaign.onTap
        )
        if registry.placements[campaign.placement]?.kind == .system {
            await complete(presentation, tapped: false)
        } else {
            presenting = presentation
        }
        return true
    }

    public func resetState(_ parts: Set<CampaignResetPart>) async {
        await prepare()
        guard var state else { return }
        if parts.contains(.counts) {
            state.history = .init()
            state.paywallDeclines = 0
        }
        if parts.contains(.sides) { state.sides = [:] }
        if parts.contains(.set) {
            state.etag = nil
            state.fetchedAt = nil
            set = nil
            await storage.saveSet(Data())
        }
        self.state = state
        await storage.saveState(state)
    }

    public func carryOverDismissal(campaign: String, at date: Date) async {
        await prepare()
        guard var state else { return }
        let current = state.history.campaigns[campaign]?.dismissedAt ?? .distantPast
        guard date > current else { return }
        state.history.campaigns[campaign, default: CampaignRecord()].dismissedAt = date
        self.state = state
        await storage.saveState(state)
    }

    public var loadedSet: CampaignLoadedSet? {
        guard let lastLoad else { return nil }
        return CampaignLoadedSet(version: lastLoad.version, result: lastLoad.result.rawValue, fetchedAt: state?.fetchedAt, etag: state?.etag)
    }

    public var history: CampaignHistory { state?.history ?? .init() }

    public var sides: [String: CampaignSide] { state?.sides ?? [:] }

    static func days(from start: Date, to end: Date, in timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
        return max(0, days)
    }
}
