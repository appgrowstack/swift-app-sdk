import CampaignCore
import CampaignSwiftUI
import Foundation
import PurchasesCore
import WebKit
#if canImport(UIKit)
import SwiftUI
import UIKit
#endif

@MainActor
public final class RemoteScreenHost: CampaignScreenPresenting {
    public static let notReadyWaitMs = 300
    public static let overlayHeight: ClosedRange<Double> = 56...160
    public static let overlayDismissSeconds = 6
    static let overlayMargin: CGFloat = 12

    public let opener: RemoteScreenOpener
    private var spares = RemoteScreenSpares<RemoteScreenWebParts>()
    var presenting: RemoteScreenRun?
    var overlay: RemoteScreenRun?
    private var held = RemoteScreenHeld<RemoteScreenRun>()
    private var building: [RemoteScreenHeldKey: Task<Void, Never>] = [:]
    private var wanted: [RemoteScreenHeldKey: RemoteScreenRequest] = [:]
    private var cards: [WeakRemoteScreenInline] = []
    private var overlayFit: RemoteScreenFit?
    private var memoryWarnings: (any NSObjectProtocol)?
    private var textSizes: (any NSObjectProtocol)?
    var environment: @MainActor () -> RemoteScreenEnvironment = { .current }
    #if canImport(UIKit)
    var window: @MainActor () -> UIWindow? = { RemoteScreenHost.keyWindow() }
    #endif

    public var bundles: RemoteScreenBundles { opener.bundles }
    public var clock: any RemoteScreenClock { opener.clock }
    public var personTurn: Int { opener.personTurn.current }
    public var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var visibleResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var onShown: (@MainActor (RemoteScreenRequest) -> Void)?
    public var onInlineClosed: (@MainActor (RemoteScreenRequest, RemoteScreenCloseHow) -> Void)?
    public var onPersonChange: (@MainActor () -> Void)?
    public private(set) var lastCloseHow: RemoteScreenCloseHow?
    public private(set) var lastPaywallClose: CampaignPaywallClose?
    public private(set) var leftWithThePerson = false
    public var inlineAgain: (@MainActor (RemoteScreenRequest, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    var paywallSteps: [Int: RemoteScreenPaywallStep] = [:]
    var paywallOrder: [Int] = []
    var nextPaywallStep = 0

    public var onPurchased: (@MainActor (StoreTransaction) -> Void)? {
        get { opener.onPurchased }
        set { opener.onPurchased = newValue }
    }

    public init(bundles: RemoteScreenBundles, purchasing: (any StorePurchasing)?, entitlements: EntitlementResolver? = nil,
                actions: [RemoteScreenAppAction] = [],
                urlHosts: Set<String> = [], lang: String = Bundle.main.preferredLocalizations.first ?? "en",
                region: String = Locale.current.region?.identifier ?? "US", clock: any RemoteScreenClock = SystemRemoteScreenClock(),
                paywallCount: (@MainActor () -> Int)? = nil, surfaces: ScreenSurfaces? = nil,
                applies: [RemoteScreenAppApply] = [], record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        let platform = RemoteScreenPlatform(
            openURL: { url in
                #if canImport(UIKit)
                UIApplication.shared.open(url)
                #endif
            },
            haptic: { RemoteScreenHaptics.play($0) })
        opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, entitlements: entitlements, actions: actions, urlHosts: urlHosts,
                                    lang: lang, region: region, platform: platform, clock: clock, paywallCount: paywallCount,
                                    surfaces: surfaces, applies: applies, record: record)
        #if canImport(UIKit)
        memoryWarnings = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropHeld() }
        }
        textSizes = NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.textSizeChanged() }
        }
        #endif
    }

    public var heldKeys: [RemoteScreenHeldKey] { held.keys }

    public func key(_ request: RemoteScreenRequest) -> RemoteScreenHeldKey {
        RemoteScreenHeldKey(request, lang: opener.lang)
    }

    public func dropHeld() {
        held.dropAll().forEach { $0.tearDown() }
    }

    public func dropStale(keeping sha256s: Set<String>) {
        held.keepOnly(sha256s: sha256s).forEach { $0.tearDown() }
        guard let surfaces = opener.surfaces else { return }
        Task { await surfaces.keepOnly(sha256s: sha256s) }
    }

    public func personChanged() {
        guard !opener.alreadyKnowsThePersonChanged() else { return }
        opener.personChanged()
        dropThePersonBefore()
    }

    func isOutdated(_ request: RemoteScreenRequest) -> Bool {
        if opener.personHasLeft {
            opener.findOutThePersonLeft()
            dropThePersonBefore()
        }
        return opener.isOutdated(request)
    }

    private func dropThePersonBefore() {
        onPersonChange?()
        held.dropAll { opener.isOutdated($0.request) }.forEach { $0.tearDown() }
        for card in cards.compactMap(\.inline) where opener.isOutdated(card.run.request) { card.discard() }
        for run in [presenting, overlay].compactMap({ $0 }) where opener.isOutdated(run.request) && !run.phase.isDone {
            run.leaveWithThePerson()
        }
        for (id, step) in paywallSteps {
            guard let run = step.run, opener.isOutdated(run.request) else { continue }
            let page = (run.surface as? RemoteScreenWebSurface)?.webView
            run.leaveWithThePerson()
            if id == paywallOrder.last { interruptSteps(.personChanged) } else { page?.isHidden = true }
        }
    }

    func textSizeChanged() {
        let environment = environment()
        let shown = cards.compactMap { $0.inline?.fit } + [overlayFit].compactMap { $0 }
        for fit in shown { fit.apply(environment) }
    }

    func track(_ inline: RemoteScreenInline) {
        cards.removeAll { $0.inline == nil }
        cards.append(WeakRemoteScreenInline(inline: inline))
    }

    public func visible(_ placement: String, source: String? = nil, facts: [String: RemoteScreenFact] = [:]) async {
        let turn = personTurn
        guard let resolver = visibleResolver, var request = await resolver(placement, source, facts) else { return }
        request.personTurn = turn
        await hold(request)
    }

    public func prepareSurface(_ request: RemoteScreenRequest) async -> Bool {
        await opener.prepareSurface(request)
    }

    public func hold(_ request: RemoteScreenRequest) async {
        guard !request.screen.kind.isInline else { return }
        let request = opener.stamped(request)
        let key = key(request)
        held.seen(key)
        if building[key] == nil, let run = held.item(key), reuse(run, for: request, key: key) { return await refreshPrices(run, request) }
        wanted[key] = request
        if let running = building[key] { return await running.value }
        let task = Task { @MainActor [weak self] in
            while let self, let next = self.wanted.removeValue(forKey: key) { await self.prepare(next, key: key) }
            self?.building[key] = nil
        }
        building[key] = task
        await task.value
    }

    private func reuse(_ run: RemoteScreenRun, for request: RemoteScreenRequest, key: RemoteScreenHeldKey) -> Bool {
        guard !isOutdated(request), !held.isLent(key), run.isUsable, !run.shouldAskAgain(opener.surfaces),
              run.composes(request, opener.surfaces) else { return false }
        run.update(facts: request.facts, packages: run.packages)
        return true
    }

    private func refreshPrices(_ run: RemoteScreenRun, _ request: RemoteScreenRequest) async {
        let packages = await opener.packages(for: request)
        guard run.isUsable, !isOutdated(run.request) else { return }
        run.update(facts: run.setup.facts, packages: packages)
    }

    private func prepare(_ request: RemoteScreenRequest, key: RemoteScreenHeldKey) async {
        guard !isOutdated(request), !held.isLent(key) else { return }
        if let run = held.item(key) {
            guard !reuse(run, for: request, key: key) else { return }
            held.remove(key, as: run.isUsable && !run.shouldAskAgain(opener.surfaces) ? .keyMismatch : .failed)?.tearDown()
        }
        await build(request, key: key)
    }

    private func build(_ request: RemoteScreenRequest, key: RemoteScreenHeldKey) async {
        #if canImport(UIKit)
        let size = presentedSize()
        #else
        let size = CGSize(width: 390, height: 844)
        #endif
        guard let run = await open(request, registeredAtMs: nil, size: size, holding: true, waits: false, fetchesMissing: true) else {
            _ = held.remove(key, as: .failed)
            return
        }
        held.keep(run, for: key).forEach { $0.tearDown() }
        guard case .failed = await run.loaded(), held.item(key) === run, !held.isLent(key) else { return }
        held.remove(key, as: .failed)?.tearDown()
    }

    func lend(_ request: RemoteScreenRequest, registeredAtMs: Int, size: CGSize)
        async -> (run: RemoteScreenRun?, render: RemoteScreenRender, miss: RemoteScreenHeldMiss) {
        let request = opener.stamped(request)
        let key = key(request)
        if let running = building[key] {
            let built = await BoundedWait.finished(within: RemoteScreenHostRules.readyTimeoutMs, clock: clock) { await running.value }
            guard built else { return (nil, .fallback, .failed) }
        }
        guard !isOutdated(request) else { return (nil, .fallback, .keyMismatch) }
        if let run = held.item(key), isOutdated(run.request) || !held.isLent(key) && run.isUsable
            && (!run.composes(request, opener.surfaces) || run.failedButIsKept(opener.surfaces)) {
            held.remove(key, as: .keyMismatch)?.tearDown()
        }
        let lent = held.lend(key)
        if lent.item?.phase == .closed { lent.item?.reset() }
        if let run = lent.item, run.isUsable {
            run.retarget(request)
            run.update(facts: request.facts, packages: run.packages)
            return (run, .prepared, .none)
        }
        if lent.item != nil {
            held.giveBack(key).forEach { $0.tearDown() }
            held.remove(key, as: .failed)?.tearDown()
        }
        let miss: RemoteScreenHeldMiss = lent.item == nil ? lent.miss : .failed
        guard let run = await open(request, registeredAtMs: registeredAtMs, size: size, holding: true, waits: false,
                                   recordsFailures: true) else {
            return (nil, .fallback, miss)
        }
        held.lendNew(run, for: key).forEach { $0.tearDown() }
        return (run, .opened, miss)
    }

    func giveBack(_ run: RemoteScreenRun, key: RemoteScreenHeldKey) {
        guard !run.wasRemoved, !isOutdated(run.request), run.phase != .closed || run.isReusable else {
            held.giveBack(key).forEach { $0.tearDown() }
            if held.item(key) === run { _ = held.remove(key) }
            return run.tearDown()
        }
        if run.phase == .closed { run.reset() }
        let failed = !run.isUsable
        held.giveBack(key).forEach { $0.tearDown() }
        if failed, held.item(key) === run { held.remove(key, as: .failed)?.tearDown() }
    }

    public func warmUp() {
        for slot in RemoteScreenSpareSlot.allCases { warm(slot) }
    }

    private func warm(_ slot: RemoteScreenSpareSlot) {
        spares.warm(slot) {
            let parts = RemoteScreenWebParts(environment: environment())
            parts.startWebContentProcess()
            return parts
        }
    }

    public func prefetch(_ screens: [RemoteScreenSpec]) async {
        await bundles.prefetch(screens)
    }

    func open(_ request: RemoteScreenRequest, registeredAtMs: Int?, size: CGSize, holding: Bool = false,
              waits: Bool = true, recordsFailures: Bool = false, fetchesMissing: Bool = false) async -> RemoteScreenRun? {
        let slot = RemoteScreenSpareSlot(request.screen.kind)
        let run = await opener.open(request, registeredAtMs: registeredAtMs, holding: holding, waits: waits,
                                    recordsFailures: recordsFailures, fetchesMissing: fetchesMissing) { [weak self] shown, data, context in
            let surface = RemoteScreenWebSurface(request: shown, bundle: data, context: context, warm: self?.spares.take(slot),
                                                 environment: self?.environment() ?? .current, held: holding)
            surface.webView.frame = CGRect(origin: .zero, size: size)
            Task { @MainActor [weak self] in self?.warm(slot) }
            return surface
        }
        guard let run, isOutdated(run.request) else { return run }
        run.tearDown()
        return nil
    }

    public func present(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil,
                        presented: @escaping @MainActor (RemoteScreenPresented) -> Void = { _ in }) async -> RemoteScreenResult {
        let request = opener.stamped(request)
        if request.screen.isOverlay { return await presentOverlay(request, registeredAtMs: registeredAtMs, presented: presented) }
        guard presenting == nil, !request.screen.kind.isInline else { return .skipped }
        #if canImport(UIKit)
        let clock = opener.clock
        let registered = registeredAtMs ?? clock.nowMs()
        let key = key(request)
        let lent = await lend(request, registeredAtMs: registered, size: presentedSize())
        guard let run = lent.run, let surface = run.surface as? RemoteScreenWebSurface else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: lent.miss, fallbackReason: .failed))
            Task { @MainActor [weak self] in await self?.hold(request) }
            return .skipped
        }
        let screen = run.request.screen.id
        guard presenting == nil, let presenter = await settledPresenter(), !isOutdated(run.request) else {
            giveBack(run, key: key)
            presented(RemoteScreenPresented(screen: screen, render: .fallback, miss: lent.miss, fallbackReason: .noPresenter))
            return .skipped
        }
        presenting = run
        lastCloseHow = nil
        lastPaywallClose = nil
        defer { presenting = nil }
        let controller = RemoteScreenViewController(run: run, webView: surface.webView, contentReady: run.isReady)
        let showing = RemoteScreenShowing(screen: screen, render: lent.render, miss: lent.miss, report: presented)
        let readyAtStart = run.isReady ? clock.nowMs() : nil
        let background = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { run.backgrounded() }
        }
        defer { NotificationCenter.default.removeObserver(background) }
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<RemoteScreenResult, Never>) in
            showing.continuation = continuation
            var presentation: RemoteScreenPresentation?
            run.onEnd = { how in
                self.lastCloseHow = how
                self.lastPaywallClose = run.paywallClose
                let result: RemoteScreenResult = how == .purchased ? .purchased : .closed
                self.close(presentation, animated: true) { showing.finish(result) }
            }
            run.onGone = {
                run.onEnd = nil
                self.close(presentation, animated: false) { showing.finish(.skipped) }
            }
            run.onLeave = { self.close(presentation, animated: true) { showing.finish(.closed) } }
            run.onRemoved = { self.close(presentation, animated: false) { showing.finish(.closed) } }
            controller.goneWatch.onGone = {
                guard !showing.finished, presentation?.isClosing != true else { return }
                run.screenWasRemoved()
            }
            showing.presentAtMs = clock.nowMs()
            let asked = RemoteScreenPresentation.present(controller, from: presenter) { showing.presented(atMs: clock.nowMs()) }
            presentation = asked
            let reveal = { (readyAtMs: Int) in
                run.reveal(registeredAtMs: registered)
                controller.showContent()
                run.markShown()
                self.onShown?(run.request)
                showing.ready(atMs: readyAtMs)
            }
            if let readyAtStart, !asked.isAwaited { return reveal(readyAtStart) }
            Task { @MainActor in
                let isAttached = await asked.attached(clock: clock)
                guard !showing.finished, !asked.isClosing else { return }
                guard isAttached else {
                    showing.fallBack(.noPresenter)
                    return showing.finish(.skipped)
                }
                if let readyAtStart { return reveal(readyAtStart) }
                let ready = await run.waitReady(untilMs: showing.presentAtMs + Self.notReadyWaitMs)
                guard !showing.finished else { return }
                guard ready else {
                    showing.fallBack(.notReady)
                    guard !run.leftWithThePerson, !run.wasRemoved else { return }
                    run.onEnd = nil
                    return self.close(asked, animated: false) { showing.finish(.skipped) }
                }
                reveal(clock.nowMs())
            }
        }
        run.onEnd = nil
        run.onGone = nil
        run.onLeave = nil
        run.onRemoved = nil
        controller.goneWatch.onGone = nil
        leftWithThePerson = run.leftWithThePerson
        if run.wasRemoved { request.removal?.mark() }
        giveBack(run, key: key)
        return result
        #else
        return .skipped
        #endif
    }

    private func presentOverlay(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                                presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> RemoteScreenResult {
        #if canImport(UIKit)
        guard overlay == nil else { return .skipped }
        let clock = opener.clock
        let registered = registeredAtMs ?? clock.nowMs()
        guard let window = self.window() else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: .notPrepared, fallbackReason: .noPresenter))
            return .skipped
        }
        let range = environment().height(Self.overlayHeight, for: request.screen)
        var request = request
        request.inlineHeight = range
        let width = window.bounds.width - 2 * Self.overlayMargin
        guard let run = await open(request, registeredAtMs: registered, size: CGSize(width: width, height: range.upperBound),
                                   recordsFailures: true),
              let surface = run.surface as? RemoteScreenWebSurface else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: .notPrepared, fallbackReason: .failed))
            return .skipped
        }
        overlay = run
        lastCloseHow = nil
        lastPaywallClose = nil
        let fit = RemoteScreenFit(surface: surface, screen: run.request.screen, given: Self.overlayHeight, height: run.readyHeight)
        fit.apply(environment())
        overlayFit = fit
        let webView = surface.webView
        webView.fitsContent()
        let banner = UIView()
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.layer.cornerRadius = 16
        banner.clipsToBounds = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(webView)
        window.addSubview(banner)
        let height = banner.heightAnchor.constraint(equalToConstant: fit.height)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: banner.topAnchor),
            webView.bottomAnchor.constraint(equalTo: banner.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            banner.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.leadingAnchor, constant: Self.overlayMargin),
            banner.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -Self.overlayMargin),
            height,
        ])
        fit.onChange = { height.constant = $0 }
        window.layoutIfNeeded()
        let hidden = CGAffineTransform(translationX: 0, y: -(banner.frame.maxY + 24))
        banner.transform = hidden
        let presentAtMs = clock.nowMs()
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) { banner.transform = .identity }
        run.markShown()
        onShown?(run.request)
        presented(RemoteScreenPresented(screen: run.request.screen.id, render: .opened, miss: .notPrepared, readyAtMs: presentAtMs,
                                        presentAtMs: presentAtMs, presentedAtMs: presentAtMs))
        let seconds = request.screen.dismissAfterSeconds ?? Self.overlayDismissSeconds
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<RemoteScreenResult, Never>) in
            let ending = RemoteScreenOverlayEnding(continuation)
            let hide = { (result: RemoteScreenResult) in
                guard !ending.hiding else { return }
                ending.hiding = true
                UIView.animate(withDuration: 0.25, animations: { banner.transform = hidden }, completion: { _ in
                    banner.removeFromSuperview()
                    ending.finish(result)
                })
            }
            run.onEnd = { how in
                self.lastCloseHow = how
                self.lastPaywallClose = run.paywallClose
                hide(how == .purchased ? .purchased : .closed)
            }
            run.onGone = { hide(.skipped) }
            run.onLeave = { hide(.closed) }
            Task { @MainActor in
                await clock.sleep(ms: seconds * 1000)
                hide(.skipped)
            }
        }
        run.onEnd = nil
        run.onGone = nil
        run.onLeave = nil
        leftWithThePerson = run.leftWithThePerson
        overlayFit = nil
        run.tearDown()
        overlay = nil
        return result
        #else
        return .skipped
        #endif
    }

    #if canImport(UIKit)
    private func close(_ presentation: RemoteScreenPresentation?, animated: Bool, then finish: @escaping @MainActor () -> Void) {
        guard let presentation, presentation.isAwaited || presentation.isUp else { return finish() }
        presentation.isClosing = true
        Task { @MainActor [clock] in
            await presentation.close(animated: animated, clock: clock)
            finish()
        }
    }

    static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
    }

    func presentedSize() -> CGSize {
        topViewController()?.view.window?.bounds.size ?? UIScreen.main.bounds.size
    }

    func settledPresenter(attempts: Int = 40) async -> UIViewController? {
        for _ in 0..<attempts {
            guard let top = topViewController() else { return nil }
            if top.presentedViewController == nil, top.transitionCoordinator == nil, !top.isBeingPresented, !top.isBeingDismissed {
                return top
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    func topViewController() -> UIViewController? {
        var top = window()?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
    #endif
}

struct WeakRemoteScreenInline {
    weak var inline: RemoteScreenInline?
}

@MainActor
final class RemoteScreenShowing {
    let screen: String
    let render: RemoteScreenRender
    let miss: RemoteScreenHeldMiss
    let report: @MainActor (RemoteScreenPresented) -> Void
    var continuation: CheckedContinuation<RemoteScreenResult, Never>?
    var presentAtMs = 0
    private(set) var finished = false
    private var readyAtMs: Int?
    private var presentedAtMs: Int?
    private var reported = false

    init(screen: String, render: RemoteScreenRender, miss: RemoteScreenHeldMiss, report: @escaping @MainActor (RemoteScreenPresented) -> Void) {
        self.screen = screen
        self.render = render
        self.miss = miss
        self.report = report
    }

    func present(clock: any RemoteScreenClock, _ show: () async -> Bool) async -> Bool {
        presentAtMs = clock.nowMs()
        ready(atMs: presentAtMs)
        guard await show() else {
            fallBack(.noPresenter)
            return false
        }
        presented(atMs: clock.nowMs())
        return true
    }

    func ready(atMs: Int) {
        readyAtMs = atMs
        send()
    }

    func presented(atMs: Int) {
        presentedAtMs = atMs
        send()
    }

    func fallBack(_ reason: RemoteScreenFallbackReason) {
        guard !reported else { return }
        reported = true
        report(RemoteScreenPresented(screen: screen, render: .fallback, miss: miss, fallbackReason: reason, presentAtMs: presentAtMs))
    }

    func finish(_ result: RemoteScreenResult) {
        guard !finished else { return }
        finished = true
        continuation?.resume(returning: result)
        continuation = nil
    }

    private func send() {
        guard !reported, let readyAtMs, let presentedAtMs else { return }
        reported = true
        report(RemoteScreenPresented(screen: screen, render: render, miss: miss, readyAtMs: readyAtMs, presentAtMs: presentAtMs,
                                     presentedAtMs: presentedAtMs))
    }
}

@MainActor
final class RemoteScreenOverlayEnding {
    private var continuation: CheckedContinuation<RemoteScreenResult, Never>?
    var hiding = false

    init(_ continuation: CheckedContinuation<RemoteScreenResult, Never>) {
        self.continuation = continuation
    }

    func finish(_ result: RemoteScreenResult) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}
