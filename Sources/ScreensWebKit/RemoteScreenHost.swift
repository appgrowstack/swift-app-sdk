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

    public var bundles: RemoteScreenBundles { opener.bundles }
    public var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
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

    func open(_ request: RemoteScreenRequest, registeredAtMs: Int?, size: CGSize) async -> RemoteScreenRun? {
        let slot = RemoteScreenSpareSlot(request.screen.kind)
        return await opener.open(request, registeredAtMs: registeredAtMs) { [weak self] shown, data in
            let surface = RemoteScreenWebSurface(request: shown, bundle: data, warm: self?.spares.take(slot), environment: .current)
            surface.webView.frame = CGRect(origin: .zero, size: size)
            Task { @MainActor [weak self] in self?.warm(slot) }
            return surface
        }
    }

    public func present(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil) async -> RemoteScreenResult {
        guard presenting == nil, !request.screen.kind.isInline else { return .skipped }
        #if canImport(UIKit)
        guard let run = await open(request, registeredAtMs: registeredAtMs, size: Self.presentedSize()),
              let surface = run.surface as? RemoteScreenWebSurface else {
            return .skipped
        }
        guard presenting == nil, let presenter = await Self.settledPresenter() else {
            run.tearDown()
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
            presenter.present(controller, animated: true) { [weak self] in
                run.markShown()
                self?.onShown?(run.request)
            }
            if controller.presentingViewController == nil { finish(.skipped) }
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
