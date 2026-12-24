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
    static let dismissWaitMs = 1500
    public static let overlayHeight: ClosedRange<Double> = 56...160
    public static let overlayDismissSeconds = 6
    static let overlayMargin: CGFloat = 12

    public let opener: RemoteScreenOpener
    private var spares = RemoteScreenSpares<RemoteScreenWebParts>()
    private var presenting: RemoteScreenRun?
    private var overlay: RemoteScreenRun?
    private var held = RemoteScreenHeld<RemoteScreenRun>()
    private var building: [RemoteScreenHeldKey: Task<Void, Never>] = [:]
    private var memoryWarnings: (any NSObjectProtocol)?

    public var bundles: RemoteScreenBundles { opener.bundles }
    public var clock: any RemoteScreenClock { opener.clock }
    public var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var visibleResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var onShown: (@MainActor (RemoteScreenRequest) -> Void)?
    public private(set) var lastCloseHow: RemoteScreenCloseHow?
    public private(set) var lastPaywallClose: CampaignPaywallClose?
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
                paywallCount: (@MainActor () -> Int)? = nil, record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        let platform = RemoteScreenPlatform(
            openURL: { url in
                #if canImport(UIKit)
                UIApplication.shared.open(url)
                #endif
            },
            haptic: { RemoteScreenHaptics.play($0) })
        opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, entitlements: entitlements, actions: actions, urlHosts: urlHosts,
                                    lang: lang, region: region, platform: platform, clock: clock, paywallCount: paywallCount, record: record)
        #if canImport(UIKit)
        memoryWarnings = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropHeld() }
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
    }

    public func visible(_ placement: String, source: String? = nil, facts: [String: RemoteScreenFact] = [:]) async {
        guard let resolver = visibleResolver, let request = await resolver(placement, source, facts) else { return }
        await hold(request)
    }

    public func hold(_ request: RemoteScreenRequest) async {
        guard !request.screen.kind.isInline else { return }
        let key = key(request)
        held.seen(key)
        if let running = building[key] { return await running.value }
        if let run = held.item(key) {
            if held.isLent(key) { return }
            if run.isUsable {
                run.update(facts: request.facts, packages: await opener.packages(for: request))
                return
            }
            held.remove(key, as: .failed)?.tearDown()
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.build(request, key: key)
        }
        building[key] = task
        await task.value
        building[key] = nil
    }

    private func build(_ request: RemoteScreenRequest, key: RemoteScreenHeldKey) async {
        #if canImport(UIKit)
        let size = Self.presentedSize()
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
        let key = key(request)
        if let running = building[key] {
            let built = await BoundedWait.finished(within: RemoteScreenHostRules.readyTimeoutMs, clock: clock) { await running.value }
            guard built else { return (nil, .fallback, .failed) }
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
            let parts = RemoteScreenWebParts(environment: .current)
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
        return await opener.open(request, registeredAtMs: registeredAtMs, holding: holding, waits: waits,
                                 recordsFailures: recordsFailures, fetchesMissing: fetchesMissing) { [weak self] shown, data, context in
            let surface = RemoteScreenWebSurface(request: shown, bundle: data, context: context, warm: self?.spares.take(slot),
                                                 environment: .current, held: holding)
            surface.webView.frame = CGRect(origin: .zero, size: size)
            Task { @MainActor [weak self] in self?.warm(slot) }
            return surface
        }
    }

    public func present(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil,
                        presented: @escaping @MainActor (RemoteScreenPresented) -> Void = { _ in }) async -> RemoteScreenResult {
        if request.screen.isOverlay { return await presentOverlay(request, registeredAtMs: registeredAtMs, presented: presented) }
        guard presenting == nil, !request.screen.kind.isInline else { return .skipped }
        #if canImport(UIKit)
        let clock = opener.clock
        let registered = registeredAtMs ?? clock.nowMs()
        let key = key(request)
        let lent = await lend(request, registeredAtMs: registered, size: Self.presentedSize())
        guard let run = lent.run, let surface = run.surface as? RemoteScreenWebSurface else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: lent.miss, fallbackReason: .failed))
            Task { @MainActor [weak self] in await self?.hold(request) }
            return .skipped
        }
        let screen = run.request.screen.id
        guard presenting == nil, let presenter = await Self.settledPresenter() else {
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
            run.onEnd = { [weak controller] how in
                self.lastCloseHow = how
                self.lastPaywallClose = run.paywallClose
                let result: RemoteScreenResult = how == .purchased ? .purchased : .closed
                self.close(controller, animated: true) { showing.finish(result) }
            }
            run.onGone = { [weak controller] in
                run.onEnd = nil
                self.close(controller, animated: false) { showing.finish(.skipped) }
            }
            showing.presentAtMs = clock.nowMs()
            presenter.present(controller, animated: true) {
                showing.presented(atMs: clock.nowMs())
            }
            guard controller.presentingViewController != nil else {
                showing.fallBack(.noPresenter)
                return showing.finish(.skipped)
            }
            let reveal = { (readyAtMs: Int) in
                run.reveal(registeredAtMs: registered)
                controller.showContent()
                run.markShown()
                self.onShown?(run.request)
                showing.ready(atMs: readyAtMs)
            }
            if let readyAtStart { return reveal(readyAtStart) }
            Task { @MainActor in
                let ready = await run.waitReady(untilMs: showing.presentAtMs + Self.notReadyWaitMs)
                guard !showing.finished else { return }
                guard ready else {
                    showing.fallBack(.notReady)
                    run.onEnd = nil
                    return self.close(controller, animated: false) { showing.finish(.skipped) }
                }
                reveal(clock.nowMs())
            }
        }
        run.onEnd = nil
        run.onGone = nil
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
        guard let window = Self.keyWindow() else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: .notPrepared, fallbackReason: .noPresenter))
            return .skipped
        }
        let range = Self.overlayHeight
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
        let clamp = { (value: Double?) in min(max(value ?? range.lowerBound, range.lowerBound), range.upperBound) }
        let webView = surface.webView
        webView.fitsContent()
        let banner = UIView()
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.layer.cornerRadius = 16
        banner.clipsToBounds = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(webView)
        window.addSubview(banner)
        let height = banner.heightAnchor.constraint(equalToConstant: clamp(surface.contentHeight ?? run.readyHeight))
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
        surface.onContentHeight = { height.constant = clamp($0) }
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
            Task { @MainActor in
                await clock.sleep(ms: seconds * 1000)
                hide(.skipped)
            }
        }
        run.onEnd = nil
        run.onGone = nil
        surface.onContentHeight = nil
        run.tearDown()
        overlay = nil
        return result
        #else
        return .skipped
        #endif
    }

    #if canImport(UIKit)
    private func close(_ controller: UIViewController?, animated: Bool, then finish: @escaping @MainActor () -> Void) {
        guard let controller, let presenting = controller.presentingViewController, !controller.isBeingDismissed else { return finish() }
        Task { @MainActor [clock] in
            await Self.dismissed(from: presenting, animated: animated, clock: clock)
            finish()
        }
    }

    static func dismissed(from presenting: UIViewController, animated: Bool, clock: any RemoteScreenClock) async {
        await BoundedWait.finished(within: dismissWaitMs, clock: clock) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                presenting.dismiss(animated: animated) { continuation.resume() }
            }
        }
    }

    static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
    }

    static func presentedSize() -> CGSize {
        topViewController()?.view.window?.bounds.size ?? UIScreen.main.bounds.size
    }

    static func settledPresenter(attempts: Int = 40) async -> UIViewController? {
        for _ in 0..<attempts {
            guard let top = topViewController() else { return nil }
            if top.presentedViewController == nil, top.transitionCoordinator == nil, !top.isBeingPresented, !top.isBeingDismissed {
                return top
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    static func topViewController() -> UIViewController? {
        var top = keyWindow()?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
    #endif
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

    func present(clock: any RemoteScreenClock, _ show: () async -> Void) async {
        presentAtMs = clock.nowMs()
        ready(atMs: presentAtMs)
        await show()
        presented(atMs: clock.nowMs())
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
