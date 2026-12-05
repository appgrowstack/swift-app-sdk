import ScreensCore
import SwiftUI
import WebKit

extension EnvironmentValues {
    @Entry public var remoteScreenHost: RemoteScreenHost?
}

public struct RemoteScreenSlot: View {
    private let placement: String
    private let facts: [String: RemoteScreenFact]
    private let height: ClosedRange<Double>
    @Environment(\.remoteScreenHost) private var host
    @State private var shown: RemoteScreenInline?

    public init(_ placement: String, facts: [String: RemoteScreenFact] = [:], height: ClosedRange<Double> = 64...160) {
        self.placement = placement
        self.facts = facts
        self.height = height
    }

    public var body: some View {
        Group {
            if let shown {
                RemoteScreenWebViewRepresentable(webView: shown.webView)
                    .frame(height: shown.height)
                    .transition(.opacity)
            }
        }
        .task(id: placement) {
            guard shown == nil, let host, let inline = await host.inline(placement, facts: facts, height: height) else { return }
            inline.onClose = { withAnimation { shown = nil } }
            withAnimation { shown = inline }
        }
    }
}

@MainActor
@Observable
final class RemoteScreenInline {
    let run: RemoteScreenRun
    let webView: WKWebView
    var height: Double
    @ObservationIgnored var onClose: (() -> Void)?

    init(run: RemoteScreenRun, webView: WKWebView, height: Double) {
        self.run = run
        self.webView = webView
        self.height = height
    }
}

extension RemoteScreenHost {
    func inline(_ placement: String, facts: [String: RemoteScreenFact], height range: ClosedRange<Double>) async -> RemoteScreenInline? {
        guard let resolver = inlineResolver, var request = await resolver(placement, facts), request.screen.kind.isInline else { return nil }
        request.inlineHeight = range
        guard let run = await open(request, registeredAtMs: nil), let surface = run.surface as? RemoteScreenWebSurface else { return nil }
        let clamp = { (value: Double?) in min(max(value ?? range.lowerBound, range.lowerBound), range.upperBound) }
        let inline = RemoteScreenInline(run: run, webView: surface.webView, height: clamp(run.readyHeight))
        run.onEnd = { [weak inline, weak run] _ in
            inline?.onClose?()
            run?.tearDown()
        }
        run.markShown()
        onShown?(run.request)
        return inline
    }
}

#if canImport(UIKit)
struct RemoteScreenWebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
struct RemoteScreenWebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
