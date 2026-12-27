import Foundation
import Observation
import PurchasesCore
import RulesCore
import SurfaceCore

public protocol RemoteScreenClock: Sendable {
    func nowMs() -> Int
    func sleep(ms: Int) async
}

public struct SystemRemoteScreenClock: RemoteScreenClock {
    private static let origin = ContinuousClock.now

    public init() {}

    public func nowMs() -> Int {
        let elapsed = ContinuousClock.now - Self.origin
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    public func sleep(ms: Int) async {
        try? await Task.sleep(for: .milliseconds(max(0, ms)))
    }
}

public struct RemoteScreenTimings: Sendable, Hashable {
    public var registeredAtMs: Int
    public var preparedAtMs: Int?
    public var webViewAtMs: Int?
    public var pageAtMs: Int?
    public var bridgeAtMs: Int?
    public var readyAtMs: Int?
    public var warm = false
    public var prepared = false

    public init(registeredAtMs: Int) {
        self.registeredAtMs = registeredAtMs
    }

    private func since(_ at: Int?) -> JSONValue {
        at.map { .int(max(0, $0 - registeredAtMs)) } ?? .null
    }

    public var props: [(String, JSONValue)] {
        [("prepare_ms", since(preparedAtMs)), ("webview_ms", since(webViewAtMs)), ("page_ms", since(pageAtMs)),
         ("bridge_ms", since(bridgeAtMs)), ("ready_ms", since(readyAtMs)), ("warm", .bool(warm)),
         ("prepared", .bool(prepared))]
    }

    public func applied(to event: RemoteScreenEvent) -> RemoteScreenEvent {
        guard event.name == "screen_shown" else { return event }
        var props = event.props
        for (key, value) in self.props { props[key] = value }
        return RemoteScreenEvent(name: event.name, props: props)
    }
}

public struct RemoteScreenOrigin: Sendable, Hashable {
    public var isMainFrame: Bool
    public var scheme: String
    public var host: String

    public init(isMainFrame: Bool, scheme: String, host: String) {
        self.isMainFrame = isMainFrame
        self.scheme = scheme
        self.host = host
    }

    public static let scheme = "ags-screen"

    public func accepts(sha256: String) -> Bool {
        isMainFrame && scheme == Self.scheme && host == sha256
    }
}

@MainActor
public protocol RemoteScreenSurface: AnyObject {
    var isWarm: Bool { get }
    func start(_ run: RemoteScreenRun)
    func deliver(_ reply: String)
    func pause()
    func resume()
    func tearDown()
    var isGone: Bool { get }
}

extension RemoteScreenSurface {
    public var isGone: Bool { false }
}

public enum RemoteScreenStepEnd: Sendable, Hashable {
    case closed(RemoteScreenCloseHow)
    case purchased
    case restored
    case failed
    case next(String)
    case openOffer
}

public struct RemoteScreenPlatform: Sendable {
    public var openURL: @MainActor @Sendable (URL) -> Void
    public var haptic: @MainActor @Sendable (RemoteScreenHaptic) -> Void

    public init(openURL: @escaping @MainActor @Sendable (URL) -> Void = { _ in },
                haptic: @escaping @MainActor @Sendable (RemoteScreenHaptic) -> Void = { _ in }) {
        self.openURL = openURL
        self.haptic = haptic
    }
}

@MainActor
public final class RemoteScreenRun {
    public enum LoadOutcome: Sendable, Hashable { case ready(height: Double?), failed }

    public private(set) var request: RemoteScreenRequest
    public private(set) var timings: RemoteScreenTimings
    public private(set) var readyHeight: Double?
    public var onEnd: ((RemoteScreenCloseHow) -> Void)?
    public var onStepEnd: ((RemoteScreenStepEnd) -> Void)?
    public var onGone: (() -> Void)?
    package var onLeave: (() -> Void)?
    package var onRemoved: (() -> Void)?
    package private(set) var wasRemoved = false
    package private(set) var leftWithThePerson = false
    public var onPurchased: (@MainActor (StoreTransaction) -> Void)?
    public private(set) var paywallClose: CampaignPaywallClose?
    public var surface: (any RemoteScreenSurface)?

    public var isUsable: Bool {
        guard let surface, !phase.isDone else { return false }
        return !surface.isGone
    }
    public private(set) var held: [RemoteScreenEvent]?

    private var machine: RemoteScreenHostMachine
    private var paywall: RemoteScreenPaywallRecorder
    private let purchases: ScreenPurchases?
    public private(set) var packages: [PurchasePackage]
    private let actions: [String: RemoteScreenAppAction]
    private let applies: [String: RemoteScreenAppApply]
    private let platform: RemoteScreenPlatform
    private let clock: any RemoteScreenClock
    private let startedAtMs: Int
    private let record: @Sendable (RemoteScreenEvent) -> Void
    private let paywallCount: @MainActor () -> Int
    private let surfaceFeed: ScreenSurfaceFeed?
    private let openTurn: (ScreenSurfaceAsk) -> ScreenSurfaceFeed?
    private var turnFeeds: [Int: ScreenSurfaceFeed] = [:]
    private var applying: [Int: [Int]] = [:]
    private var showing = 0
    private var answeredAtMs: Int?
    private var pushesBeforeTheFirstMessage: [String]?
    private var outcome: LoadOutcome?
    private var waiting: CheckedContinuation<LoadOutcome, Never>?
    private var readyWaiters: [Int: CheckedContinuation<Bool, Never>] = [:]
    private var nextWaiter = 0
    private var timeout: Task<Void, Never>?
    private var restored = false
    private var waitingForPurchase: [Int]?
    private var storeCalls = 0
    private var wasRemovedDuringStoreCall = false

    public convenience init(request: RemoteScreenRequest, setup: RemoteScreenHostSetup, purchasing: (any StorePurchasing)?,
                entitlements: EntitlementResolver? = nil, packages: [PurchasePackage] = [],
                actions: [String: RemoteScreenAppAction], platform: RemoteScreenPlatform, clock: any RemoteScreenClock,
                timings: RemoteScreenTimings, paywallCount: @escaping @MainActor () -> Int = { 1 }, held: [RemoteScreenEvent]? = nil,
                applies: [String: RemoteScreenAppApply] = [:], record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        self.init(request: request, setup: setup, purchasing: purchasing, entitlements: entitlements, packages: packages, actions: actions,
                  platform: platform, clock: clock, timings: timings, paywallCount: paywallCount, held: held, surfaceFeed: nil, applies: applies,
                  record: record)
    }

    init(request: RemoteScreenRequest, setup: RemoteScreenHostSetup, purchasing: (any StorePurchasing)?,
         entitlements: EntitlementResolver?, packages: [PurchasePackage], actions: [String: RemoteScreenAppAction],
         platform: RemoteScreenPlatform, clock: any RemoteScreenClock, timings: RemoteScreenTimings,
         paywallCount: @escaping @MainActor () -> Int, held: [RemoteScreenEvent]?, surfaceFeed: ScreenSurfaceFeed?,
         applies: [String: RemoteScreenAppApply], openTurn: @escaping (ScreenSurfaceAsk) -> ScreenSurfaceFeed? = { _ in nil },
         record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        self.request = request
        self.surfaceFeed = surfaceFeed
        self.applies = applies
        self.openTurn = openTurn
        self.held = held
        self.paywallCount = paywallCount
        self.purchases = purchasing.map { ScreenPurchases(purchasing: $0, entitlements: entitlements) }
        self.packages = packages
        self.actions = actions
        self.platform = platform
        self.clock = clock
        self.timings = timings
        self.record = record
        startedAtMs = clock.nowMs()
        machine = RemoteScreenHostMachine(setup: setup)
        paywall = RemoteScreenPaywallRecorder(plan: setup.plan)
        guard let surfaceFeed else { return }
        pushesBeforeTheFirstMessage = []
        surfaceFeed.onArrival = { [weak self] arrived in self?.surfaceArrived(arrived) }
    }

    package var isReusable: Bool { surfaceFeed == nil || machine.setup.surface?.state == .done }

    package func composes(_ request: RemoteScreenRequest, _ surfaces: ScreenSurfaces?) -> Bool {
        guard let surfaceFeed else { return true }
        return surfaceFeed.ask == ScreenSurfaceAsk(request.with(screen: self.request.screen), lang: machine.setup.lang)
            && surfaces?.belongsToCurrentPerson(surfaceFeed) != false
    }

    private var surfaceFailed: Bool { surfaceFeed != nil && machine.setup.surface?.state == .failed }

    package func shouldAskAgain(_ surfaces: ScreenSurfaces?) -> Bool {
        surfaceFailed && surfaces?.hasPerson == true
    }

    package func failedButIsKept(_ surfaces: ScreenSurfaces?) -> Bool {
        guard surfaceFailed, let surfaceFeed else { return false }
        return surfaces?.keeps(surfaceFeed.ask) == true
    }

    private func surfaceArrived(_ arrived: ScreenSurface) {
        handle(machine.step(.surface(atMs: now, arrived)))
    }

    package var isAnswering: Bool {
        guard let answeredAtMs, !phase.isDone else { return false }
        return !applying.isEmpty || clock.nowMs() - answeredAtMs < RemoteScreenHostRules.answeringMs
    }

    private func turnArrived(_ arrived: ScreenSurface, _ n: Int) {
        handle(machine.step(.surface(atMs: now, arrived, turn: n)))
    }

    private func ask(_ n: Int, step: String, answers: [String: JSONValue]) {
        guard let surfaceFeed, let first = surfaceFeed.call, let feed = openTurn(surfaceFeed.ask.with(turn: ScreenSurfaceTurn(
            step: step, answers: answers, thread: first, after: call(before: answers) ?? first))) else {
            return turnArrived(ScreenSurface(state: .failed), n)
        }
        turnFeeds[n] = feed
        feed.onArrival = { [weak self] arrived in self?.turnArrived(arrived, n) }
    }

    private func call(before answers: [String: JSONValue]) -> String? {
        turnFeeds.values
            .filter { feed in
                guard let earlier = feed.ask.turn?.answers, feed.call != nil else { return false }
                return earlier.count < answers.count && earlier.allSatisfy { answers[$0] == $1 }
            }
            .max { ($0.ask.turn?.answers.count ?? 0) < ($1.ask.turn?.answers.count ?? 0) }?.call
    }

    private func stopTurns() {
        turnFeeds.values.forEach { $0.stop() }
        turnFeeds = [:]
    }

    private func stopSurface() {
        stopTurns()
        guard let surfaceFeed, surfaceFeed.isOpen else { return }
        surfaceFeed.stop()
        surfaceArrived(ScreenSurface(state: .failed))
    }

    private func push(_ text: String) {
        if pushesBeforeTheFirstMessage != nil {
            pushesBeforeTheFirstMessage?.append(text)
        } else {
            surface?.deliver(text)
        }
    }

    private func deliverWaitingPushes() {
        let waiting = pushesBeforeTheFirstMessage ?? []
        pushesBeforeTheFirstMessage = nil
        waiting.forEach { surface?.deliver($0) }
    }

    public var phase: RemoteScreenHostPhase { machine.state.phase }

    public var isReady: Bool { phase == .shown }

    public var setup: RemoteScreenHostSetup { machine.setup }

    public var closeCorner: RemoteScreenClose.Corner { RemoteScreenClose.corner(request.screen.close, lang: machine.setup.lang) }

    private var now: Int { max(0, clock.nowMs() - startedAtMs) }

    public func load(on surface: any RemoteScreenSurface, webViewAtMs: Int) async -> LoadOutcome {
        start(on: surface, webViewAtMs: webViewAtMs)
        return await loaded()
    }

    public func start(on surface: any RemoteScreenSurface, webViewAtMs: Int) {
        self.surface = surface
        timings.webViewAtMs = webViewAtMs
        timings.warm = surface.isWarm
        surface.start(self)
        armTimeout()
    }

    public func loaded() async -> LoadOutcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<LoadOutcome, Never>) in
            if let outcome { continuation.resume(returning: outcome) } else { waiting = continuation }
        }
    }

    public func waitReady(untilMs deadline: Int) async -> Bool {
        if isReady { return true }
        if phase.isDone { return false }
        nextWaiter += 1
        let id = nextWaiter
        let timer = Task { @MainActor [weak self, clock] in
            await clock.sleep(ms: deadline - clock.nowMs())
            guard !Task.isCancelled else { return }
            self?.readyWaiters.removeValue(forKey: id)?.resume(returning: false)
        }
        let ready = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in readyWaiters[id] = continuation }
        timer.cancel()
        return ready
    }

    public func update(facts: [String: RemoteScreenFact], packages: [PurchasePackage]) {
        self.packages = packages
        update(facts: facts, products: packages.compactMap { RemoteScreenProduct(package: $0) })
    }

    public func restep(_ step: RemoteScreenFlowStep?, facts: [String: RemoteScreenFact]) {
        machine.restep(step)
        update(facts: facts, products: machine.setup.products)
    }

    func update(facts: [String: RemoteScreenFact], products: [RemoteScreenProduct]) {
        var next = machine.setup
        next.facts = facts
        next.products = products
        next.offer = request.paywall?.offer
        next.closable = request.paywall?.closable
        guard next.context != machine.setup.context || next.products != machine.setup.products else { return }
        machine.reoffer(next.offer, closable: next.closable)
        handle(machine.step(.update(atMs: now, facts: facts, products: products)))
    }

    public func backgrounded() {
        guard phase == .shown else { return }
        paywall.backgrounded(at: Date()).forEach(record)
    }

    public func retarget(_ request: RemoteScreenRequest) {
        self.request = request
        machine.retarget(RemoteScreenPlan(request))
        machine.restep(request.paywall?.step)
        if held == nil, phase == .shown {
            paywall.retarget(machine.setup.plan)
        } else {
            paywall = RemoteScreenPaywallRecorder(plan: machine.setup.plan)
        }
    }

    public func reset() {
        guard phase == .closed else { return }
        surface?.pause()
        held = []
        restored = false
        wasRemovedDuringStoreCall = false
        paywallClose = nil
        answeredAtMs = nil
        applying = [:]
        showing += 1
        paywall = RemoteScreenPaywallRecorder(plan: machine.setup.plan)
        timings = RemoteScreenTimings(registeredAtMs: clock.nowMs())
        handle(machine.step(.reset(atMs: now)))
        armTimeout()
    }

    private func armTimeout() {
        timeout?.cancel()
        let started = machine.state.startedAtMs
        timeout = Task { @MainActor [weak self, clock, startedAtMs] in
            await clock.sleep(ms: RemoteScreenHostRules.readyTimeoutMs - max(0, clock.nowMs() - startedAtMs - started))
            guard let self, !Task.isCancelled else { return }
            self.handle(self.machine.step(.tick(atMs: max(self.now, started + RemoteScreenHostRules.readyTimeoutMs))))
        }
    }

    public func receive(_ text: String, from origin: RemoteScreenOrigin) {
        guard origin.accepts(sha256: request.screen.sha256) else { return }
        if timings.bridgeAtMs == nil { timings.bridgeAtMs = clock.nowMs() }
        deliverWaitingPushes()
        handle(machine.step(.message(atMs: now, text)))
    }

    public func pageLoaded() {
        if timings.pageAtMs == nil { timings.pageAtMs = clock.nowMs() }
    }

    public func broken() {
        handle(machine.fail(.bridgeError))
    }

    public func gone() {
        guard phase == .shown else { return broken() }
        onGone?()
    }

    public func nativeClose(_ how: RemoteScreenCloseHow) {
        handle(machine.step(.nativeClose(atMs: now, how: how)))
    }

    package func screenWasRemoved() {
        guard !leftWithThePerson, !wasRemoved, !phase.isDone else { return }
        wasRemovedDuringStoreCall = storeCalls > 0
        guard !wasRemovedDuringStoreCall else { return }
        wasRemoved = true
        onRemoved?()
        tearDown()
    }

    package func leaveWithThePerson() {
        guard !leftWithThePerson, !wasRemoved, !phase.isDone else { return }
        leftWithThePerson = true
        onLeave?()
        tearDown()
    }

    public func endStep() -> CampaignPaywallClose? {
        let notify = onStepEnd
        onStepEnd = nil
        nativeClose(.action)
        onStepEnd = notify
        return paywallClose
    }

    public func reveal(registeredAtMs: Int) {
        guard let events = held else { return }
        held = nil
        let at = clock.nowMs()
        timings.registeredAtMs = registeredAtMs
        timings.readyAtMs = at
        timings.prepared = true
        machine.reveal(atMs: max(0, at - startedAtMs))
        for event in events { record(timings.applied(to: retargeted(event))) }
        surface?.resume()
    }

    private func retargeted(_ event: RemoteScreenEvent) -> RemoteScreenEvent {
        guard event.name == "screen_shown" else { return event }
        let plan = machine.setup.plan
        var props = event.props
        props["placement"] = .string(plan.placement)
        props["campaign"] = .string(plan.campaign)
        props["price_tier"] = plan.priceTier.map(JSONValue.string) ?? .null
        props["set_version"] = .int(plan.setVersion)
        return RemoteScreenEvent(name: event.name, props: props)
    }

    static func isPlanSelection(_ event: RemoteScreenEvent) -> Bool {
        event.name == "screen_action" && event.props["action"] == .string("plan_selected")
    }

    static func isAnswer(_ event: RemoteScreenEvent) -> Bool {
        event.name == "screen_action" && event.props["action"] == .string("surface_answer")
    }

    public func markShown() {
        paywall.shown(at: Date(), nth: paywallCount).forEach(record)
    }

    public func tearDown() {
        timeout?.cancel()
        surfaceFeed?.stop()
        stopTurns()
        surface?.tearDown()
        surface = nil
        resolve(.failed)
        settleWaiters(false)
    }

    private func resolve(_ value: LoadOutcome) {
        guard outcome == nil else { return }
        outcome = value
        waiting?.resume(returning: value)
        waiting = nil
    }

    private func settleWaiters(_ ready: Bool) {
        let waiters = readyWaiters
        readyWaiters = [:]
        for waiter in waiters.values { waiter.resume(returning: ready) }
    }

    private func handle(_ step: RemoteScreenHostStep) {
        guard !leftWithThePerson, !wasRemoved else { return }
        if let push = step.push { self.push(push.json.text) }
        if step.state.phase == .shown, timings.readyAtMs == nil, step.effects.contains(where: { if case .show = $0 { true } else { false } }) {
            timings.readyAtMs = clock.nowMs()
        }
        if step.events.contains(where: Self.isPlanSelection) { paywall.selectedPlan() }
        if step.applying != nil || step.effects.contains(where: \.isTurn) || step.events.contains(where: Self.isAnswer) { answeredAtMs = clock.nowMs() }
        if held != nil {
            held?.append(contentsOf: step.events)
        } else {
            for event in step.events { record(timings.applied(to: event)) }
        }
        if let reply = step.reply { surface?.deliver(reply) }
        for effect in step.effects where held == nil || !effect.waitsForSight { perform(effect) }
        if step.state.phase == .shown { timeout?.cancel(); settleWaiters(true) }
        if step.state.phase == .failed { timeout?.cancel(); settleWaiters(false) }
        if let call = step.applying { answer(call) }
        guard let call = step.waiting else { return }
        if case .purchase(let id, _) = call {
            if waitingForPurchase != nil { waitingForPurchase?.append(id); return }
            waitingForPurchase = []
        }
        storeCalls += 1
        Task { @MainActor in await self.answer(call) }
    }

    private func answer(_ call: RemoteScreenApplyCall) {
        let tap = call.apply.tap
        if applying[tap] != nil {
            applying[tap]?.append(call.id)
            return
        }
        guard held == nil, let app = applies[call.apply.name] else { return handle(machine.settle(call, .failed)) }
        applying[tap] = []
        let asked = showing
        Task { @MainActor in
            let result = await app.run(call.apply)
            guard asked == showing else {
                RemoteScreenHostRules.settle(machine.setup, machine.state, call, result).events.forEach(record)
                return
            }
            let sameTap = applying.removeValue(forKey: tap) ?? []
            answeredAtMs = clock.nowMs()
            handle(machine.settle(call, result))
            for id in sameTap { surface?.deliver(RemoteScreenHostRules.reply(id, result: .string(result.rawValue))) }
        }
    }

    private func answer(_ call: RemoteScreenStoreCall) async {
        let answer: RemoteScreenStoreAnswer
        switch call {
        case .purchase(_, let packageID):
            let product = machine.setup.products.first { $0.sells(packageID) }
            guard let purchases, let product, let package = packages.package(packageID) else {
                answer = .purchase(.failed)
                break
            }
            paywall.purchaseTapped(product, at: Date()).forEach(record)
            let outcome = await purchases.purchase(package, option: request.paywall?.purchaseOption)
            let result = RemoteScreenPurchaseResult(outcome)
            if case .purchased(let transaction) = outcome { onPurchased?(transaction) }
            paywall.purchaseResult(product, result, at: Date()).forEach(record)
            answer = .purchase(result)
        case .restore:
            let result: RemoteScreenRestoreResult = if let purchases { RemoteScreenRestoreResult(await purchases.restore()) } else { .failed }
            restored = result == .restored
            answer = .restore(result)
        }
        var sameAnswer: [Int] = []
        if case .purchase = call {
            sameAnswer = waitingForPurchase ?? []
            waitingForPurchase = nil
        }
        storeCalls -= 1
        handle(machine.settle(call, answer, at: now))
        let wasRemoved = wasRemovedDuringStoreCall
        if wasRemoved { screenWasRemoved() }
        guard case .purchase(let result) = answer else { return }
        for id in sameAnswer { surface?.deliver(RemoteScreenHostRules.reply(id, result: .string(result.rawValue))) }
        if result == .failed, !wasRemoved, request.paywall?.step != nil { onStepEnd?(.failed) }
    }

    public var wasRestored: Bool { restored }

    private func perform(_ effect: RemoteScreenHostEffect) {
        switch effect {
        case .show(let height):
            readyHeight = height
            resolve(.ready(height: height))
        case .fallback:
            resolve(.failed)
        case .close(let how):
            stopSurface()
            let now = Date()
            paywall.closed(how, restored: restored, at: now).forEach(record)
            paywallClose = paywall.close(how, at: now)
            onEnd?(how)
            onStepEnd?(how == .purchased ? (restored ? .restored : .purchased) : .closed(how))
        case .next(let name):
            onStepEnd?(.next(name))
        case .openOffer:
            onStepEnd?(.openOffer)
        case .report(let turn):
            (turn.map { turnFeeds[$0] } ?? surfaceFeed)?.report()
        case .turn(let n, let step, let answers):
            ask(n, step: step, answers: answers)
        case .purchase, .restore, .apply:
            break
        case .action(let name, let args):
            if let action = actions[name] { Task { @MainActor in await action.run(args) } }
        case .openURL(let text):
            if let url = URL(string: text) { platform.openURL(url) }
        case .haptic(let kind):
            platform.haptic(kind)
        }
    }
}

@MainActor
@Observable
package final class RemoteScreenPersonTurn {
    package fileprivate(set) var current = 0
}

@MainActor
public final class RemoteScreenOpener {
    public let bundles: RemoteScreenBundles
    private let purchasing: (any StorePurchasing)?
    private let entitlements: EntitlementResolver?
    public var onPurchased: (@MainActor (StoreTransaction) -> Void)?
    private let actions: [String: RemoteScreenAppAction]
    private let applies: [String: RemoteScreenAppApply]
    private let urlHosts: Set<String>
    public let lang: String
    private let region: String
    private let platform: RemoteScreenPlatform
    public let clock: any RemoteScreenClock
    private let paywallCount: @MainActor () -> Int
    private let record: @Sendable (RemoteScreenEvent) -> Void
    package let surfaces: ScreenSurfaces?
    package let personTurn = RemoteScreenPersonTurn()
    private var personID: String?
    private var foundOutAlone = false
    private var lastRead: [OfferingID: [PurchasePackage]] = [:]

    public init(bundles: RemoteScreenBundles, purchasing: (any StorePurchasing)?, entitlements: EntitlementResolver? = nil,
                actions: [RemoteScreenAppAction] = [],
                urlHosts: Set<String> = [], lang: String, region: String, platform: RemoteScreenPlatform = .init(),
                clock: any RemoteScreenClock = SystemRemoteScreenClock(), paywallCount: (@MainActor () -> Int)? = nil,
                surfaces: ScreenSurfaces? = nil, applies: [RemoteScreenAppApply] = [],
                record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        self.surfaces = surfaces
        self.applies = Dictionary(applies.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        personID = surfaces?.person()
        let shownPaywalls = RemoteScreenShownPaywalls()
        self.paywallCount = paywallCount ?? { shownPaywalls.next() }
        self.bundles = bundles
        self.purchasing = purchasing
        self.entitlements = entitlements
        self.actions = Dictionary(actions.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        self.urlHosts = urlHosts
        self.lang = lang
        self.region = region
        self.platform = platform
        self.clock = clock
        self.record = record
    }

    package func personChanged() {
        personTurn.current += 1
        personID = surfaces?.person()
        surfaces?.personChanged()
    }

    package var personHasLeft: Bool { surfaces.map { $0.person() != personID } ?? false }

    package func findOutThePersonLeft() {
        personChanged()
        foundOutAlone = true
    }

    package func alreadyKnowsThePersonChanged() -> Bool {
        defer { foundOutAlone = false }
        return foundOutAlone && !personHasLeft
    }

    package func stamped(_ request: RemoteScreenRequest) -> RemoteScreenRequest {
        var request = request
        request.personTurn = request.personTurn ?? personTurn.current
        return request
    }

    package func isOutdated(_ request: RemoteScreenRequest) -> Bool {
        guard request.screen.surface != nil, let turn = request.personTurn else { return false }
        return turn != personTurn.current || personHasLeft
    }

    public func packages(for request: RemoteScreenRequest) async -> [PurchasePackage] {
        guard !request.screen.kind.isInline, let purchasing else { return [] }
        let id = OfferingID(rawValue: request.offering ?? "default")
        guard let read = try? await purchasing.offering(id).packages, !read.isEmpty else { return lastRead[id] ?? [] }
        lastRead[id] = read
        return read
    }

    public func prepareSurface(_ request: RemoteScreenRequest) async -> Bool {
        guard !isOutdated(request), RemoteScreenSelection.failure(request.screen, stored: .matches) == nil, let surfaces,
              let ask = ScreenSurfaceAsk(request, lang: lang) else { return false }
        return await surfaces.prepare(ask, for: request.personTurn == nil ? surfaces.person() : personID)
    }

    private func surfaceFeed(for request: RemoteScreenRequest) async -> ScreenSurfaceFeed? {
        guard request.surface == nil, !isOutdated(request), let surfaces, let ask = ScreenSurfaceAsk(request, lang: lang) else { return nil }
        let feed = surfaces.open(ask, for: request.personTurn == nil ? surfaces.person() : personID)
        await surfaces.lookedUp(feed)
        return feed
    }

    public func open(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil, holding: Bool = false, waits: Bool = true,
                     surface makeSurface: (RemoteScreenRequest, Data, JSONValue) -> any RemoteScreenSurface) async -> RemoteScreenRun? {
        await open(request, registeredAtMs: registeredAtMs, holding: holding, waits: waits, recordsFailures: false,
                   surface: makeSurface)
    }

    public func open(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil, holding: Bool = false, waits: Bool = true,
                     recordsFailures: Bool, fetchesMissing: Bool = false,
                     surface makeSurface: (RemoteScreenRequest, Data, JSONValue) -> any RemoteScreenSurface) async -> RemoteScreenRun? {
        let registered = registeredAtMs ?? clock.nowMs()
        var held: [RemoteScreenEvent]? = holding ? [] : nil
        let note = { (event: RemoteScreenEvent) in
            if held != nil { held?.append(event) } else { self.record(event) }
        }
        var screens = request.screens
        screens[request.screen.id] = request.screen
        let packages = await packages(for: request)
        let products = packages.compactMap { RemoteScreenProduct(package: $0) }
        var tried: Set<String> = []
        var next = request.screen.id
        while next != "skip", tried.insert(next).inserted, let spec = screens[next] {
            next = spec.fallback.text
            let stored = fetchesMissing ? await bundles.storedOrFetched(sha256: spec.sha256) : await bundles.stored(sha256: spec.sha256)
            if fetchesMissing, stored == .missing, Task.isCancelled { return nil }
            if let reason = RemoteScreenSelection.failure(spec, stored: stored.hash) {
                note(.failed(screen: spec.id, reason: reason))
                continue
            }
            guard case .ready(let data) = stored else { continue }
            if spec.kind == .paywall, products.isEmpty {
                note(.failed(screen: spec.id, reason: .noProducts))
                continue
            }
            var timings = RemoteScreenTimings(registeredAtMs: registered)
            timings.preparedAtMs = clock.nowMs()
            let shown = request.with(screen: spec)
            let surfaceFeed = await surfaceFeed(for: shown)
            let composed = shown.surface ?? surfaceFeed?.surface ?? spec.surface.map { _ in ScreenSurface(state: .failed) }
            let setup = RemoteScreenHostSetup(
                plan: RemoteScreenPlan(shown), lang: lang, region: region, actions: actions.mapValues(\.args), urlHosts: urlHosts,
                products: products, screenFacts: spec.facts, facts: request.facts, step: request.paywall?.step, offer: request.paywall?.offer,
                closable: request.paywall?.closable, surface: composed, applies: applies.mapValues(\.args))
            let run = RemoteScreenRun(request: shown, setup: setup, purchasing: purchasing, entitlements: entitlements, packages: packages,
                                      actions: actions, platform: platform, clock: clock, timings: timings, paywallCount: paywallCount,
                                      held: held, surfaceFeed: surfaceFeed, applies: applies,
                                      openTurn: { [surfaces, person = surfaceFeed?.person] ask in surfaces?.open(ask, for: person) },
                                      record: record)
            run.onPurchased = { [weak self] transaction in self?.onPurchased?(transaction) }
            let surface = makeSurface(shown, data, setup.context)
            guard waits else {
                run.start(on: surface, webViewAtMs: clock.nowMs())
                return run
            }
            if case .ready = await run.load(on: surface, webViewAtMs: clock.nowMs()) { return run }
            held = run.held
            run.tearDown()
        }
        if recordsFailures { held?.forEach { self.record($0) } }
        return nil
    }
}

@MainActor
private final class RemoteScreenShownPaywalls {
    private var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
