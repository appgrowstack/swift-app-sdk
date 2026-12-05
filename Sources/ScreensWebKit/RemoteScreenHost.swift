import Foundation
import ScreensCore
import WebKit
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class RemoteScreenHost {
    public let opener: RemoteScreenOpener
    private var spare: RemoteScreenWebParts?
    private var presenting: RemoteScreenRun?

    public var bundles: RemoteScreenBundles { opener.bundles }
    public var inlineResolver: (@MainActor (String, [String: RemoteScreenFact]) async -> RemoteScreenRequest?)?
    public var onShown: (@MainActor (RemoteScreenRequest) -> Void)?

    public init(bundles: RemoteScreenBundles, purchasing: (any RemoteScreenPurchasing)?, actions: [RemoteScreenAppAction] = [],
                urlHosts: Set<String> = [], lang: String = Bundle.main.preferredLocalizations.first ?? "en",
                region: String = Locale.current.region?.identifier ?? "US", clock: any RemoteScreenClock = SystemRemoteScreenClock(),
                record: @escaping @Sendable (RemoteScreenEvent) -> Void) {
        let platform = RemoteScreenPlatform(
            openURL: { url in
                #if canImport(UIKit)
                UIApplication.shared.open(url)
                #endif
            },
            haptic: { RemoteScreenHaptics.play($0) })
        opener = RemoteScreenOpener(bundles: bundles, purchasing: purchasing, actions: actions, urlHosts: urlHosts, lang: lang, region: region,
                                    platform: platform, clock: clock, record: record)
    }

    public func warmUp() {
        guard spare == nil else { return }
        spare = RemoteScreenWebParts(environment: .current)
    }

    public func prefetch(_ screens: [RemoteScreenSpec]) async {
        await bundles.prefetch(screens)
    }

    func open(_ request: RemoteScreenRequest, registeredAtMs: Int?) async -> RemoteScreenRun? {
        await opener.open(request, registeredAtMs: registeredAtMs) { [weak self] shown, data in
            let warm = self?.spare
            self?.spare = nil
            return RemoteScreenWebSurface(request: shown, bundle: data, warm: warm, environment: .current)
        }
    }

    public func present(_ request: RemoteScreenRequest, registeredAtMs: Int? = nil) async -> RemoteScreenResult {
        guard presenting == nil, !request.screen.kind.isInline else { return .skipped }
        #if canImport(UIKit)
        guard let run = await open(request, registeredAtMs: registeredAtMs), let surface = run.surface as? RemoteScreenWebSurface else {
            return .skipped
        }
        guard let presenter = Self.topViewController() else {
            run.tearDown()
            return .skipped
        }
        presenting = run
        defer { presenting = nil }
        let controller = RemoteScreenViewController(run: run, webView: surface.webView)
        return await withCheckedContinuation { continuation in
            var finished = false
            run.onEnd = { [weak controller] how in
                guard !finished else { return }
                finished = true
                let result: RemoteScreenResult = how == .purchased ? .purchased : .closed
                if let controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
                    controller.dismiss(animated: true) { run.tearDown(); continuation.resume(returning: result) }
                } else {
                    run.tearDown()
                    continuation.resume(returning: result)
                }
            }
            presenter.present(controller, animated: true) { [weak self] in
                run.markShown()
                self?.onShown?(run.request)
            }
        }
        #else
        return .skipped
        #endif
    }

    #if canImport(UIKit)
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
    #endif
}
