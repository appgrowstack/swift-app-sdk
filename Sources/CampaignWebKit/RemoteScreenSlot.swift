import CampaignCore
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
    @State private var requested = false
    @State private var width: Double?

    public init(_ placement: String, facts: [String: RemoteScreenFact] = [:], height: ClosedRange<Double> = 64...160) {
        self.placement = placement
        self.facts = facts
        self.height = height
    }

    public var body: some View {
        ZStack {
            if let shown {
                RemoteScreenWebViewRepresentable(webView: shown.webView)
                    .frame(height: shown.height)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 > 0 ? $0 : nil }
        .task(id: SlotLoad(placement: placement, ready: width != nil)) {
            guard !requested, shown == nil, let host, let width else { return }
            requested = true
            guard let inline = await host.inline(placement, facts: facts, height: height, width: width) else {
                requested = false
                return
            }
            inline.onClose = { withAnimation { shown = nil } }
            withAnimation { shown = inline }
        }
    }
}

extension View {
    public func remoteScreenVisible(_ placement: String, source: String? = nil, facts: [String: RemoteScreenFact] = [:]) -> some View {
        modifier(RemoteScreenVisible(asked: VisibleAsk(placement: placement, source: source, facts: facts)))
    }
}

private struct VisibleAsk: Hashable {
    let placement: String
    let source: String?
    let facts: [String: RemoteScreenFact]
}

private struct RemoteScreenVisible: ViewModifier {
    let asked: VisibleAsk
    @Environment(\.remoteScreenHost) private var host

    func body(content: Content) -> some View {
        content
            .task(id: asked) { await host?.visible(asked.placement, source: asked.source, facts: asked.facts) }
            .onAppear { Task { await host?.visible(asked.placement, source: asked.source, facts: asked.facts) } }
    }
}

private struct SlotLoad: Hashable {
    let placement: String
    let ready: Bool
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
    func inline(_ placement: String, facts: [String: RemoteScreenFact], height range: ClosedRange<Double>,
                width: Double) async -> RemoteScreenInline? {
        guard let resolver = inlineResolver, var request = await resolver(placement, facts), request.screen.kind.isInline else { return nil }
        request.inlineHeight = range
        guard let run = await open(request, registeredAtMs: nil, size: CGSize(width: width, height: range.upperBound), fetchesMissing: true),
              let surface = run.surface as? RemoteScreenWebSurface else { return nil }
        let clamp = { (value: Double?) in min(max(value ?? range.lowerBound, range.lowerBound), range.upperBound) }
        surface.webView.fitsContent()
        let inline = RemoteScreenInline(run: run, webView: surface.webView, height: clamp(surface.contentHeight ?? run.readyHeight))
        surface.onContentHeight = { [weak inline] height in
            let fitted = clamp(height)
            guard let inline, inline.height != fitted else { return }
            inline.height = fitted
        }
        run.onEnd = { [weak inline, weak run] _ in
            inline?.onClose?()
            run?.tearDown()
        }
        run.onGone = { [weak inline, weak run] in
            inline?.onClose?()
            run?.tearDown()
        }
        run.markShown()
        onShown?(run.request)
        return inline
    }
}

extension WKWebView {
    func fitsContent() {
        #if canImport(UIKit)
        scrollView.isScrollEnabled = false
        scrollView.bounces = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.setContentOffset(.zero, animated: false)
        #endif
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
