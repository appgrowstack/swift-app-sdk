import CampaignCore
import Foundation
import WebKit
#if canImport(UIKit)
import UIKit
#endif

public enum RemoteScreenScheme {
    public static let name = RemoteScreenOrigin.scheme
    public static let hostName = "agsScreenHost"
    static let heightName = "agsScreenHeight"

    public static func contentSecurityPolicy(scriptSHA256: String?) -> String {
        let script = scriptSHA256.map { "'sha256-\($0)'" } ?? "'none'"
        return "default-src 'none'; script-src \(script); style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:"
    }

    static func url(_ sha256: String) -> URL { URL(string: "\(name)://\(sha256)/")! }

    static func isInside(_ url: URL?, sha256: String) -> Bool {
        guard let url else { return false }
        return url.scheme == name && url.host() == sha256
    }
}

final class RemoteScreenSchemeHandler: NSObject, WKURLSchemeHandler {
    struct Page {
        let sha256: String
        let bundle: Data
        let scriptSHA256: String?
    }

    private let lock = NSLock()
    private var current: Page?

    func serve(_ page: Page) { lock.withLock { current = page } }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let page = lock.withLock { current }
        let url = task.request.url ?? URL(string: "\(RemoteScreenScheme.name)://none/")!
        let isRoot = page.map { RemoteScreenScheme.isInside(url, sha256: $0.sha256) } == true
            && (url.path() == "/" || url.path().isEmpty || url.path() == "/index.html")
        let headers = [
            "Content-Type": isRoot ? "text/html; charset=utf-8" : "text/plain",
            "Content-Security-Policy": RemoteScreenScheme.contentSecurityPolicy(scriptSHA256: page?.scriptSHA256),
            "Cache-Control": "no-store",
        ]
        let body = isRoot ? page?.bundle ?? Data() : Data()
        let response = HTTPURLResponse(url: url, statusCode: isRoot ? 200 : 404, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(body)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

@MainActor
enum RemoteScreenWebViewFactory {
    static let hostScript = """
    (function () {
      var handler = window.webkit.messageHandlers.\(RemoteScreenScheme.hostName);
      var host = {};
      Object.defineProperty(host, 'postMessage', {
        value: function (text) { handler.postMessage(String(text)); }, writable: false, configurable: false
      });
      Object.defineProperty(host, 'onmessage', { value: null, writable: true, configurable: false });
      Object.defineProperty(window, '\(RemoteScreenScheme.hostName)', { value: Object.seal(host), writable: false, configurable: false });
      window.alert = function () {}; window.confirm = function () { return false; }; window.prompt = function () { return null; };
      window.open = function () { return null; };
    })();
    """

    static let contentHeightScript = """
    (function () {
      var handler = window.webkit.messageHandlers.\(RemoteScreenScheme.heightName);
      var body = document.body;
      if (!handler || !body || typeof ResizeObserver !== 'function') { return; }
      var last = 0;
      var measure = function () {
        var bottom = 0;
        for (var i = 0; i < body.children.length; i++) {
          bottom = Math.max(bottom, body.children[i].getBoundingClientRect().bottom);
        }
        var height = Math.ceil(bottom + window.scrollY);
        if (height > 0 && height !== last) { last = height; handler.postMessage(height); }
      };
      var observer = new ResizeObserver(measure);
      for (var i = 0; i < body.children.length; i++) { observer.observe(body.children[i]); }
      new MutationObserver(function (records) {
        records.forEach(function (record) {
          record.addedNodes.forEach(function (node) { if (node.nodeType === 1) { observer.observe(node); } });
        });
        measure();
      }).observe(body, { childList: true });
    })();
    """

    static let deliverScript = "var h = window.\(RemoteScreenScheme.hostName); if (h && typeof h.onmessage === 'function') { h.onmessage({ data: data }); }"

    static func textScaleScript(_ scale: Double) -> String {
        "document.documentElement.style.setProperty('--ags-text-scale', '\(scale)');"
    }

    static func environmentScript(textScale: Double, dark: Bool, reduceMotion: Bool) -> String {
        """
        (function () {
          var root = document.documentElement;
          \(textScaleScript(textScale))
          root.style.setProperty('color-scheme', '\(dark ? "dark" : "light")');
          root.setAttribute('data-ags-theme', '\(dark ? "dark" : "light")');
          \(reduceMotion ? "root.setAttribute('data-ags-reduce-motion', '');" : "")
          var style = document.createElement('style');
          style.textContent = 'html{-webkit-text-size-adjust:calc(var(--ags-text-scale)*100%);font-family:-apple-system,system-ui,sans-serif}'
            + '*{-webkit-touch-callout:none;-webkit-user-select:none;user-select:none;-webkit-tap-highlight-color:transparent}'
            + '\(reduceMotion ? "*,*::before,*::after{animation:none!important;transition:none!important}" : "")';
          (document.head || root).appendChild(style);
          var meta = document.createElement('meta');
          meta.name = 'viewport';
          meta.content = 'width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover';
          (document.head || root).appendChild(meta);
        })();
        """
    }

    static func make(scheme: RemoteScreenSchemeHandler, handler: any WKScriptMessageHandler,
                     textScale: Double, dark: Bool, reduceMotion: Bool) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(scheme, forURLScheme: RemoteScreenScheme.name)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        #if canImport(UIKit)
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.dataDetectorTypes = []
        #endif
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: hostScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: environmentScript(textScale: textScale, dark: dark, reduceMotion: reduceMotion),
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: contentHeightScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.add(handler, contentWorld: .page, name: RemoteScreenScheme.hostName)
        controller.add(handler, contentWorld: .page, name: RemoteScreenScheme.heightName)
        configuration.userContentController = controller

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        #if canImport(UIKit)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.scrollView.minimumZoomScale = 1
        webView.scrollView.maximumZoomScale = 1
        #endif
        return webView
    }
}

@MainActor
final class RemoteScreenWebGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
    var sha256: String = ""
    var onFailure: (() -> Void)?
    var onFinish: (() -> Void)?
    var onGone: (() -> Void)?

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        RemoteScreenScheme.isInside(action.request.url, sha256: sha256) && action.targetFrame?.isMainFrame != false ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinish?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { onFailure?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { onFailure?() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onGone?() }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {}
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool { false }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? { nil }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    #if canImport(UIKit)
    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
    #endif
}
