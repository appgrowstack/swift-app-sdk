import Foundation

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

    private func since(_ at: Int?) -> ScreenJSON {
        at.map { .int(max(0, $0 - registeredAtMs)) } ?? .null
    }

    public var props: [(String, ScreenJSON)] {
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
    public var onGone: (() -> Void)?
    public private(set) var paywallClose: CampaignPaywallClose?
    public var surface: (any RemoteScreenSurface)?

    public var isUsable: Bool {
        guard let surface, !phase.isDone else { return false }
        return !surface.isGone
    }
    public private(set) var held: [RemoteScreenEvent]?

    private var machine: RemoteScreenHostMachine
    private var paywall: RemoteScreenPaywallRecorder
    private let purchasing: (any RemoteScreenPurchasing)?
    private let actions: [String: RemoteScreenAppAction]
    private let platform: RemoteScreenPlatform
    private let clock: any RemoteScreenClock
    private let startedAtMs: Int
    private let record: @Sendable (RemoteScreenEvent) -> Void
    private let paywallCount: @MainActor () -> Int
    private var outcome: LoadOutcome?
    private var waiting: CheckedContinuation<LoadOutcome, Never>?
    private var readyWaiters: [Int: CheckedContinuation<Bool, Never>] = [:]
    private var nextWaiter = 0
    private var timeout: Task<Void, Never>?
    private var restored = false
    private var waitingForPurchase: [Int]?

    public init(request: RemoteScreenRequest, setup: RemoteScreenHostSetup, purchasing: (any RemoteScreenPurchasing)?,
                actions: [String: RemoteScreenAppAction], platform: RemoteScreenPlatform, clock: any RemoteScreenClock,
                timings: RemoteScreenTimings, paywallCount: @escaping @MainActor () -> Int = { 1 }, held: [RemoteScreenEvent]? = nil,
                record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        self.request = request
        self.held = held
        self.paywallCount = paywallCount
        self.purchasing = purchasing
        self.actions = actions
        self.platform = platform
        self.clock = clock
        self.timings = timings
        self.record = record
        startedAtMs = clock.nowMs()
        machine = RemoteScreenHostMachine(setup: setup)
        paywall = RemoteScreenPaywallRecorder(plan: setup.plan)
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

    public func update(facts: [String: RemoteScreenFact], products: [RemoteScreenProduct]) {
        var next = machine.setup
        next.facts = facts
        next.products = products
        guard next.context != machine.setup.context || next.products != machine.setup.products else { return }
        handle(machine.step(.update(atMs: now, facts: facts, products: products)))
    }

    public func backgrounded() {
        guard phase == .shown else { return }
        paywall.backgrounded(at: Date()).forEach(record)
    }

    public func retarget(_ request: RemoteScreenRequest) {
        self.request = request
        machine.retarget(RemoteScreenPlan(request))
        paywall = RemoteScreenPaywallRecorder(plan: machine.setup.plan)
    }

    public func reset() {
        guard phase == .closed else { return }
        surface?.pause()
        held = []
        restored = false
        paywallClose = nil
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
        props["price_tier"] = plan.priceTier.map(ScreenJSON.string) ?? .null
        props["set_version"] = .int(plan.setVersion)
        return RemoteScreenEvent(name: event.name, props: props)
    }

    static func isPlanSelection(_ event: RemoteScreenEvent) -> Bool {
        event.name == "screen_action" && event.props["action"] == .string("plan_selected")
    }

    public func markShown() {
        paywall.shown(at: Date(), nth: paywallCount).forEach(record)
    }

    public func tearDown() {
        timeout?.cancel()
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
        if let push = step.push { surface?.deliver(push.json.text) }
        if step.state.phase == .shown, timings.readyAtMs == nil, step.effects.contains(where: { if case .show = $0 { true } else { false } }) {
            timings.readyAtMs = clock.nowMs()
        }
        if step.events.contains(where: Self.isPlanSelection) { paywall.selectedPlan() }
        if held != nil {
            held?.append(contentsOf: step.events)
        } else {
            for event in step.events { record(timings.applied(to: event)) }
        }
        if let reply = step.reply { surface?.deliver(reply) }
        for effect in step.effects where held == nil || !effect.waitsForSight { perform(effect) }
        if step.state.phase == .shown { timeout?.cancel(); settleWaiters(true) }
        if step.state.phase == .failed { timeout?.cancel(); settleWaiters(false) }
        guard let call = step.waiting else { return }
        if case .purchase(let id, _) = call {
            if waitingForPurchase != nil { waitingForPurchase?.append(id); return }
            waitingForPurchase = []
        }
        Task { @MainActor in await self.answer(call) }
    }

    private func answer(_ call: RemoteScreenStoreCall) async {
        let answer: RemoteScreenStoreAnswer
        switch call {
        case .purchase(_, let packageID):
            let product = machine.setup.products.first { $0.packageID == packageID }
            guard let purchasing, let product else {
                answer = .purchase(.failed)
                break
            }
            paywall.purchaseTapped(product, at: Date()).forEach(record)
            let result = await purchasing.purchase(packageID: packageID, offering: request.offering)
            paywall.purchaseResult(product, result, at: Date()).forEach(record)
            answer = .purchase(result)
        case .restore:
            let result = await purchasing?.restore() ?? .failed
            restored = result == .restored
            answer = .restore(result)
        }
        var sameAnswer: [Int] = []
        if case .purchase = call {
            sameAnswer = waitingForPurchase ?? []
            waitingForPurchase = nil
        }
        handle(machine.settle(call, answer, at: now))
        guard case .purchase(let result) = answer else { return }
        for id in sameAnswer { surface?.deliver(RemoteScreenHostRules.reply(id, result: .string(result.rawValue))) }
    }

    private func perform(_ effect: RemoteScreenHostEffect) {
        switch effect {
        case .show(let height):
            readyHeight = height
            resolve(.ready(height: height))
        case .fallback:
            resolve(.failed)
        case .close(let how):
            let now = Date()
            paywall.closed(how, restored: restored, at: now).forEach(record)
            paywallClose = paywall.close(how, at: now)
            onEnd?(how)
        case .purchase, .restore:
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
public final class RemoteScreenOpener {
    public let bundles: RemoteScreenBundles
    private let purchasing: (any RemoteScreenPurchasing)?
    private let actions: [String: RemoteScreenAppAction]
    private let urlHosts: Set<String>
    public let lang: String
    private let region: String
    private let platform: RemoteScreenPlatform
    public let clock: any RemoteScreenClock
    private let paywallCount: @MainActor () -> Int
    private let record: @Sendable (RemoteScreenEvent) -> Void

    public init(bundles: RemoteScreenBundles, purchasing: (any RemoteScreenPurchasing)?, actions: [RemoteScreenAppAction] = [],
                urlHosts: Set<String> = [], lang: String, region: String, platform: RemoteScreenPlatform = .init(),
                clock: any RemoteScreenClock = SystemRemoteScreenClock(), paywallCount: (@MainActor () -> Int)? = nil,
                record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        let shownPaywalls = RemoteScreenShownPaywalls()
        self.paywallCount = paywallCount ?? { shownPaywalls.next() }
        self.bundles = bundles
        self.purchasing = purchasing
        self.actions = Dictionary(actions.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        self.urlHosts = urlHosts
        self.lang = lang
        self.region = region
        self.platform = platform
        self.clock = clock
        self.record = record
    }

    public func products(for request: RemoteScreenRequest) async -> [RemoteScreenProduct] {
        request.screen.kind.isInline ? [] : await purchasing?.products(offering: request.offering) ?? []
    }

    public func open(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil, holding: Bool = false, waits: Bool = true,
                     surface makeSurface: (RemoteScreenRequest, Data, ScreenJSON) -> any RemoteScreenSurface) async -> RemoteScreenRun? {
        await open(request, registeredAtMs: registeredAtMs, holding: holding, waits: waits, recordsFailures: false,
                   surface: makeSurface)
    }

    public func open(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil, holding: Bool = false, waits: Bool = true,
                     recordsFailures: Bool, fetchesMissing: Bool = false,
                     surface makeSurface: (RemoteScreenRequest, Data, ScreenJSON) -> any RemoteScreenSurface) async -> RemoteScreenRun? {
        let registered = registeredAtMs ?? clock.nowMs()
        var held: [RemoteScreenEvent]? = holding ? [] : nil
        let note = { (event: RemoteScreenEvent) in
            if held != nil { held?.append(event) } else { self.record(event) }
        }
        var screens = request.screens
        screens[request.screen.id] = request.screen
        let products = await products(for: request)
        var tried: Set<String> = []
        var next = request.screen.id
        while next != "app", tried.insert(next).inserted, let spec = screens[next] {
            next = spec.fallback.text
            let stored = fetchesMissing ? await bundles.storedOrFetched(sha256: spec.sha256) : await bundles.stored(sha256: spec.sha256)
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
            let setup = RemoteScreenHostSetup(
                plan: RemoteScreenPlan(shown), lang: lang, region: region, actions: actions.mapValues(\.args), urlHosts: urlHosts,
                products: products, screenFacts: spec.facts, facts: request.facts)
            let run = RemoteScreenRun(request: shown, setup: setup, purchasing: purchasing, actions: actions, platform: platform,
                                      clock: clock, timings: timings, paywallCount: paywallCount, held: held, record: record)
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
