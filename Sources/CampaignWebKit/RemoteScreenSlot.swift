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
    @State private var card = RemoteScreenCard()
    @State private var width: Double?

    public init(_ placement: String, facts: [String: RemoteScreenFact] = [:], height: ClosedRange<Double> = 64...160) {
        self.placement = placement
        self.facts = facts
        self.height = height
    }

    public var body: some View {
        ZStack {
            if let shown = card.inline {
                RemoteScreenWebViewRepresentable(webView: shown.webView)
                    .id(ObjectIdentifier(shown))
                    .frame(height: shown.height)
                    .animation(nil, value: shown.height)
                    .frame(height: shown.height, alignment: .top)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 > 0 ? $0 : nil }
        .task(id: SlotLoad(placement: placement, ready: width != nil, personTurn: host?.personTurn)) {
            guard let host, let width else { return }
            card.show(RemoteScreenCard.Ask(host: host, placement: placement, facts: facts, height: height, width: width))
        }
        .onChange(of: facts, initial: true) { card.update($1) }
        .onDisappear { card.hide() }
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

private struct VisibleLoad: Hashable {
    let asked: VisibleAsk
    let personTurn: Int?
}

private struct RemoteScreenVisible: ViewModifier {
    let asked: VisibleAsk
    @Environment(\.remoteScreenHost) private var host

    func body(content: Content) -> some View {
        content
            .task(id: VisibleLoad(asked: asked, personTurn: host?.personTurn)) {
                await host?.visible(asked.placement, source: asked.source, facts: asked.facts)
            }
            .onAppear { Task { await host?.visible(asked.placement, source: asked.source, facts: asked.facts) } }
    }
}

private struct SlotLoad: Hashable {
    let placement: String
    let ready: Bool
    let personTurn: Int?
}

@MainActor
@Observable
final class RemoteScreenCard {
    struct Ask {
        let host: RemoteScreenHost
        let placement: String
        var facts: [String: RemoteScreenFact]
        let height: ClosedRange<Double>
        let width: Double
        let personTurn: Int

        @MainActor
        init(host: RemoteScreenHost, placement: String, facts: [String: RemoteScreenFact], height: ClosedRange<Double>, width: Double) {
            self.host = host
            self.placement = placement
            self.facts = facts
            self.height = height
            self.width = width
            personTurn = host.personTurn
        }
    }

    private(set) var inline: RemoteScreenInline?
    @ObservationIgnored private var ask: Ask?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var waitsForPerson = false
    @ObservationIgnored private var wasHidden = false
    @ObservationIgnored private var again: RemoteScreenRequest?

    @ObservationIgnored private var shownFacts: [String: RemoteScreenFact] = [:]
    @ObservationIgnored private var latestFacts: [String: RemoteScreenFact]?

    var isLoading: Bool { loading != nil }

    deinit {
        loading?.cancel()
    }

    func hide() {
        wasHidden = true
    }

    func show(_ next: Ask) {
        let before = ask
        let isBack = wasHidden
        ask = next
        if let latestFacts { ask?.facts = latestFacts }
        wasHidden = false
        if let before, before.placement != next.placement {
            loading?.cancel()
            loading = nil
            again = nil
        } else if let before, before.personTurn != next.personTurn, !waitsForPerson, !isBack {
            return
        }
        load()
    }

    func update(_ facts: [String: RemoteScreenFact]) {
        latestFacts = facts
        ask?.facts = facts
        composeAgainIfFactsChanged()
    }

    private func composeAgainIfFactsChanged() {
        guard loading == nil, let inline, let ask, ask.personTurn == ask.host.personTurn else { return }
        guard inline.run.request.screen.surface != nil, !inline.run.isAnswering, inline.reads(ask.facts, otherThan: shownFacts) else { return }
        again = inline.run.request
        load(replacing: inline)
    }

    private func load(replacing shown: RemoteScreenInline? = nil) {
        guard inline === shown, loading == nil, let ask else { return }
        waitsForPerson = false
        let last = again
        again = nil
        loading = Task { [weak self] in
            let loaded = await ask.host.inline(ask.placement, again: last, replaces: shown != nil, facts: ask.facts, height: ask.height, width: ask.width)
            guard !Task.isCancelled else { return }
            self?.finish(loaded, for: ask)
        }
    }

    private func finish(_ loaded: RemoteScreenInline?, for asked: Ask) {
        loading = nil
        let replaced = inline
        if let replaced, replaced.run.isAnswering, asked.personTurn == asked.host.personTurn {
            loaded?.run.tearDown()
            return
        }
        guard let loaded else {
            if let replaced {
                if let ask, ask.personTurn == ask.host.personTurn, replaced.reads(ask.facts, otherThan: asked.facts) {
                    again = replaced.run.request
                    load(replacing: replaced)
                    return
                }
                inline = nil
                replaced.run.tearDown()
            }
            guard asked.personTurn != asked.host.personTurn else { return }
            waitsForPerson = true
            if ask?.personTurn == asked.host.personTurn { load() }
            return
        }
        loaded.onClose = { [weak self] in self?.close() }
        let request = loaded.run.request
        loaded.onDiscard = { [weak self] in
            self?.again = request
            self?.waitsForPerson = true
            self?.inline = nil
        }
        shownFacts = asked.facts
        replaced?.run.tearDown()
        withAnimation { inline = loaded }
        composeAgainIfFactsChanged()
    }

    private func close() {
        if inline != nil {
            loading?.cancel()
            loading = nil
            again = nil
        }
        withAnimation { inline = nil }
    }
}

@MainActor
@Observable
final class RemoteScreenInline {
    let run: RemoteScreenRun
    let webView: WKWebView
    private(set) var height: Double
    @ObservationIgnored let fit: RemoteScreenFit
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onDiscard: (() -> Void)?

    init(run: RemoteScreenRun, webView: WKWebView, fit: RemoteScreenFit) {
        self.run = run
        self.webView = webView
        self.fit = fit
        height = fit.height
        fit.onChange = { [weak self] height in
            withAnimation(Self.heightAnimation) { self?.height = height }
        }
    }

    private static var heightAnimation: Animation? {
        #if canImport(UIKit)
        UIAccessibility.isReduceMotionEnabled ? nil : .smooth(duration: 0.3)
        #else
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.3)
        #endif
    }

    deinit {
        Task { @MainActor [run] in run.tearDown() }
    }

    func reads(_ facts: [String: RemoteScreenFact], otherThan before: [String: RemoteScreenFact]) -> Bool {
        run.request.screen.facts.contains { !Self.isSame(facts[$0], before[$0]) }
    }

    private static func isSame(_ one: RemoteScreenFact?, _ other: RemoteScreenFact?) -> Bool {
        if case .double(let one) = one, case .double(let other) = other, one.isNaN, other.isNaN { return true }
        return one == other
    }

    func discard() {
        onDiscard?()
        run.tearDown()
    }
}

@MainActor
final class RemoteScreenFit {
    private let surface: RemoteScreenWebSurface
    private let screen: RemoteScreenSpec
    private let given: ClosedRange<Double>
    private var range: ClosedRange<Double>
    private var content: Double?
    private(set) var height: Double
    var onChange: ((Double) -> Void)?

    init(surface: RemoteScreenWebSurface, screen: RemoteScreenSpec, given: ClosedRange<Double>, height: Double?) {
        self.surface = surface
        self.screen = screen
        self.given = given
        range = given
        content = surface.contentHeight ?? height
        self.height = given.lowerBound
        surface.onContentHeight = { [weak self] in self?.measured($0) }
    }

    func apply(_ environment: RemoteScreenEnvironment) {
        if screen.surface != nil { surface.scaleText(to: environment.textScale) }
        range = environment.height(given, for: screen)
        fit()
    }

    private func measured(_ content: Double) {
        self.content = content
        fit()
    }

    private func fit() {
        let fitted = min(max(content ?? range.lowerBound, range.lowerBound), range.upperBound)
        guard fitted != height else { return }
        height = fitted
        onChange?(fitted)
    }
}

extension RemoteScreenHost {
    func inline(_ placement: String, again last: RemoteScreenRequest? = nil, replaces: Bool = false, facts: [String: RemoteScreenFact], height range: ClosedRange<Double>,
                width: Double) async -> RemoteScreenInline? {
        let turn = personTurn
        guard var request = await inlineRequest(placement, again: last, facts: facts), request.screen.isInline else { return nil }
        request.personTurn = turn
        let scaled = environment().height(range, for: request.screen)
        request.inlineHeight = scaled
        guard let run = await open(request, registeredAtMs: nil, size: CGSize(width: width, height: scaled.upperBound), fetchesMissing: true),
              let surface = run.surface as? RemoteScreenWebSurface else { return nil }
        guard !Task.isCancelled else {
            run.tearDown()
            return nil
        }
        surface.webView.fitsContent()
        let fit = RemoteScreenFit(surface: surface, screen: run.request.screen, given: range, height: run.readyHeight)
        fit.apply(environment())
        let inline = RemoteScreenInline(run: run, webView: surface.webView, fit: fit)
        run.onEnd = { [weak self, weak inline, weak run] how in
            inline?.onClose?()
            if let run { self?.onInlineClosed?(run.request, how) }
            run?.tearDown()
        }
        run.onGone = { [weak inline, weak run] in
            inline?.onClose?()
            run?.tearDown()
        }
        track(inline)
        run.markShown()
        if !replaces { onShown?(run.request) }
        return inline
    }

    private func inlineRequest(_ placement: String, again last: RemoteScreenRequest?, facts: [String: RemoteScreenFact]) async -> RemoteScreenRequest? {
        if let last, let inlineAgain { return await inlineAgain(last, facts) }
        return await inlineResolver?(placement, facts)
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
