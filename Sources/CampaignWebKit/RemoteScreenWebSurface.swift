import CampaignCore
import Foundation
import RulesCore
import WebKit
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class RemoteScreenWebParts {
    let webView: WKWebView
    let scheme = RemoteScreenSchemeHandler()
    let proxy = WeakMessageHandler()
    let guardDelegate = RemoteScreenWebGuard()
    fileprivate(set) var textScale: Double

    init(environment: RemoteScreenEnvironment) {
        textScale = environment.textScale
        webView = RemoteScreenWebViewFactory.make(scheme: scheme, handler: proxy, textScale: environment.textScale, dark: environment.dark,
                                                  reduceMotion: environment.reduceMotion)
        webView.navigationDelegate = guardDelegate
        webView.uiDelegate = guardDelegate
    }

    func startWebContentProcess() {
        webView.evaluateJavaScript("0", completionHandler: nil)
    }
}

@MainActor
final class RemoteScreenWebSurface: NSObject, RemoteScreenSurface {
    let parts: RemoteScreenWebParts
    let isWarm: Bool
    private let sha256: String
    private weak var run: RemoteScreenRun?
    private(set) var contentHeight: Double?
    private(set) var isGone = false
    var onContentHeight: ((Double) -> Void)?

    var webView: WKWebView { parts.webView }

    init(request: RemoteScreenRequest, bundle: Data, context: JSONValue, warm: RemoteScreenWebParts?, environment: RemoteScreenEnvironment,
         held: Bool = false) {
        sha256 = request.screen.sha256
        isWarm = warm != nil
        parts = warm ?? RemoteScreenWebParts(environment: environment)
        parts.webView.configuration.userContentController.addUserScript(
            WKUserScript(source: RemoteScreenHold.contextScript(context), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if held {
            parts.webView.configuration.userContentController.addUserScript(
                WKUserScript(source: RemoteScreenHold.pauseScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        parts.scheme.serve(.init(sha256: request.screen.sha256, bundle: bundle, scriptSHA256: request.screen.scriptSHA256))
        parts.guardDelegate.sha256 = request.screen.sha256
        super.init()
        parts.proxy.target = self
    }

    func start(_ run: RemoteScreenRun) {
        self.run = run
        parts.guardDelegate.onFailure = { [weak run] in run?.broken() }
        parts.guardDelegate.onFinish = { [weak run] in run?.pageLoaded() }
        parts.guardDelegate.onGone = { [weak self, weak run] in
            self?.isGone = true
            run?.gone()
        }
        webView.load(URLRequest(url: RemoteScreenScheme.url(sha256)))
    }

    func scaleText(to scale: Double) {
        guard parts.textScale != scale else { return }
        parts.textScale = scale
        webView.evaluateJavaScript(RemoteScreenWebViewFactory.textScaleScript(scale), completionHandler: nil)
    }

    func pause() {
        webView.evaluateJavaScript(RemoteScreenHold.pauseScript, completionHandler: nil)
    }

    func resume() {
        webView.evaluateJavaScript(RemoteScreenHold.resumeScript, completionHandler: nil)
    }

    func deliver(_ reply: String) {
        webView.callAsyncJavaScript(RemoteScreenWebViewFactory.deliverScript, arguments: ["data": reply], in: nil, in: .page, completionHandler: nil)
    }

    func tearDown() {
        onContentHeight = nil
        parts.guardDelegate.onFailure = nil
        parts.guardDelegate.onFinish = nil
        parts.guardDelegate.onGone = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.stopLoading()
    }

    func receive(_ message: WKScriptMessage) {
        if message.name == RemoteScreenScheme.heightName {
            guard message.frameInfo.isMainFrame, let height = (message.body as? NSNumber)?.doubleValue, height.isFinite, height > 0 else { return }
            contentHeight = height
            onContentHeight?(height)
            return
        }
        guard let text = message.body as? String else { return }
        let origin = message.frameInfo.securityOrigin
        run?.receive(text, from: RemoteScreenOrigin(isMainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host))
    }
}

@MainActor
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: RemoteScreenWebSurface?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message)
    }
}

struct RemoteScreenEnvironment {
    var textScale: Double
    var dark: Bool
    var reduceMotion: Bool

    func height(_ range: ClosedRange<Double>, for screen: RemoteScreenSpec) -> ClosedRange<Double> {
        guard screen.surface != nil else { return range }
        let scale = max(1, textScale)
        return range.lowerBound...(range.upperBound * scale * scale)
    }

    #if canImport(UIKit)
    static func textScale(_ size: UIContentSizeCategory) -> Double {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        return (UIFontMetrics(forTextStyle: .body).scaledValue(for: 17, compatibleWith: traits) / 17 * 100).rounded() / 100
    }
    #endif

    @MainActor static var current: RemoteScreenEnvironment {
        #if canImport(UIKit)
        let traits = UITraitCollection.current
        return RemoteScreenEnvironment(
            textScale: textScale(UIApplication.shared.preferredContentSizeCategory),
            dark: traits.userInterfaceStyle == .dark,
            reduceMotion: UIAccessibility.isReduceMotionEnabled
        )
        #else
        return RemoteScreenEnvironment(textScale: 1, dark: false, reduceMotion: false)
        #endif
    }
}

@MainActor
enum RemoteScreenHaptics {
    static func play(_ kind: RemoteScreenHaptic) {
        #if canImport(UIKit)
        switch kind {
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        #endif
    }
}
