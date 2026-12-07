import Foundation
import ScreensCore
import WebKit
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class RemoteScreenHost {
    public let opener: RemoteScreenOpener
    private var spares = RemoteScreenSpares<RemoteScreenWebParts>()
    private var presenting: RemoteScreenRun?
    private var prepared = RemoteScreenPrepared<RemoteScreenRun>()
    private var preparing: [String: Task<Void, Never>] = [:]
    private var memoryWarnings: (any NSObjectProtocol)?

    public var bundles: RemoteScreenBundles { opener.bundles }
    public var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var prepareResolver: (@MainActor (String, String?, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var onShown: (@MainActor (RemoteScreenRequest) -> Void)?

    public init(bundles: RemoteScreenBundles, purchasing: (any RemoteScreenPurchasing)?, actions: [RemoteScreenAppAction] = [],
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
        opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, actions: actions, urlHosts: urlHosts, lang: lang, region: region,
                                    platform: platform, clock: clock, paywallCount: paywallCount, record: record)
        #if canImport(UIKit)
        memoryWarnings = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropPrepared() }
        }
        #endif
    }

    public var preparedCount: Int { prepared.count }

    public func dropPrepared() {
        prepared.dropAll().forEach { $0.tearDown() }
    }

    public func dropPrepared(otherThan setVersion: Int) {
        prepared.drop(otherThan: setVersion).forEach { $0.tearDown() }
    }

    public func prepare(_ placement: String, source: String? = nil, facts: [String: RemoteScreenFact] = [:]) async {
        guard let resolver = prepareResolver, let request = await resolver(placement, source, facts) else { return }
        await prepare(request)
    }

    public func prepare(_ request: RemoteScreenRequest) async {
        guard presenting == nil, !request.screen.kind.isInline else { return }
        let key = RemoteScreenPreparedKey(request)
        if let running = preparing[request.placement] { return await running.value }
        guard !prepared.has(key, atMs: opener.clock.nowMs()) else { return }
        #if canImport(UIKit)
        let size = Self.presentedSize()
        #else
        let size = CGSize(width: 390, height: 844)
        #endif
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let run = await self.open(request, registeredAtMs: nil, size: size, holding: true) else {
                return self.prepared.failed(request.placement)
            }
            self.prepared.keep(run, for: key, atMs: self.opener.clock.nowMs()).forEach { $0.tearDown() }
        }
        preparing[request.placement] = task
        await task.value
        preparing[request.placement] = nil
    }

    func takePrepared(_ request: RemoteScreenRequest, registeredAtMs: Int) async -> (run: RemoteScreenRun?, miss: RemoteScreenPreparedMiss) {
        if let running = preparing[request.placement] { await running.value }
        let taken = prepared.take(RemoteScreenPreparedKey(request), atMs: opener.clock.nowMs())
        taken.dropped.forEach { $0.tearDown() }
        guard let run = taken.item else { return (nil, taken.miss) }
        guard run.phase == .shown, let surface = run.surface as? RemoteScreenWebSurface else {
            run.tearDown()
            return (nil, .failed)
        }
        run.reveal(registeredAtMs: registeredAtMs)
        surface.resume()
        return (run, .none)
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

    func open(_ request: RemoteScreenRequest, registeredAtMs: Int?, size: CGSize, holding: Bool = false) async -> RemoteScreenRun? {
        let slot = RemoteScreenSpareSlot(request.screen.kind)
        return await opener.open(request, registeredAtMs: registeredAtMs, holding: holding) { [weak self] shown, data in
            let surface = RemoteScreenWebSurface(request: shown, bundle: data, warm: self?.spares.take(slot), environment: .current,
                                                 held: holding)
            surface.webView.frame = CGRect(origin: .zero, size: size)
            Task { @MainActor [weak self] in self?.warm(slot) }
            return surface
        }
    }

    public func present(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil,
                        presented: @escaping @MainActor (RemoteScreenPresented) -> Void = { _ in }) async -> RemoteScreenResult {
        guard presenting == nil, !request.screen.kind.isInline else { return .skipped }
        #if canImport(UIKit)
        let clock = opener.clock
        let registered = registeredAtMs ?? clock.nowMs()
        let taken = await takePrepared(request, registeredAtMs: registered)
        let render: RemoteScreenRender = taken.run == nil ? .opened : .prepared
        let opened = taken.run == nil ? await open(request, registeredAtMs: registered, size: Self.presentedSize()) : taken.run
        guard let run = opened, let surface = run.surface as? RemoteScreenWebSurface else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: taken.miss))
            return .skipped
        }
        let readyAtMs = clock.nowMs()
        let fallback = { presented(RemoteScreenPresented(screen: run.request.screen.id, render: .fallback, miss: taken.miss, readyAtMs: readyAtMs)) }
        guard presenting == nil, let presenter = await Self.settledPresenter() else {
            run.tearDown()
            fallback()
            return .skipped
        }
        presenting = run
        defer { presenting = nil }
        let controller = RemoteScreenViewController(run: run, webView: surface.webView)
        return await withCheckedContinuation { continuation in
            var finished = false
            let finish = { (result: RemoteScreenResult) in
                guard !finished else { return }
                finished = true
                run.tearDown()
                continuation.resume(returning: result)
            }
            run.onEnd = { [weak controller] how in
                let result: RemoteScreenResult = how == .purchased ? .purchased : .closed
                guard let controller, let presenting = controller.presentingViewController, !controller.isBeingDismissed else {
                    return finish(result)
                }
                presenting.dismiss(animated: true) { finish(result) }
            }
            let presentAtMs = clock.nowMs()
            presenter.present(controller, animated: true) {
                presented(RemoteScreenPresented(screen: run.request.screen.id, render: render, miss: taken.miss, readyAtMs: readyAtMs,
                                                presentAtMs: presentAtMs, presentedAtMs: clock.nowMs()))
            }
            guard controller.presentingViewController != nil else {
                fallback()
                return finish(.skipped)
            }
            run.markShown()
            onShown?(run.request)
        }
        #else
        return .skipped
        #endif
    }

    #if canImport(UIKit)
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
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
    #endif
}
