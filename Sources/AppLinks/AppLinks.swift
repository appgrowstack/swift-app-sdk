import Foundation
import Observation

@MainActor
@Observable
public final class AppLinks {
    public typealias Handler = @MainActor (AppRouteDestination) -> Void

    public let routes: AppRoutes
    public private(set) var pendingDestination: AppRouteDestination?
    public private(set) var ready: Set<AppRouteNeed> = []

    @ObservationIgnored private var handlers: [String: Handler] = [:]
    @ObservationIgnored private var state: AppLinksState
    @ObservationIgnored private let storage: any AppLinksStorage
    @ObservationIgnored private let attribution: AttributionReporter?
    @ObservationIgnored private let clipboard: any LinkClipboard
    @ObservationIgnored private let openStart: @MainActor () -> Void
    @ObservationIgnored private let record: @Sendable (LinkEvent) -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var pasteTaken = false

    public init(
        routes: AppRoutes,
        attribution: AttributionReporter? = nil,
        storage: any AppLinksStorage = UserDefaultsAppLinksStorage(),
        clipboard: any LinkClipboard = SystemLinkClipboard(),
        openStart: @escaping @MainActor () -> Void = {},
        record: @escaping @Sendable (LinkEvent) -> Void = { _ in },
        now: @escaping () -> Date = Date.init
    ) {
        self.routes = routes
        self.attribution = attribution
        self.storage = storage
        self.clipboard = clipboard
        self.openStart = openStart
        self.record = record
        self.now = now
        state = storage.load()
        pendingDestination = state.pending?.destination
        if let attribution, attribution.isFirstLaunch, !state.pasteOffered, !state.deferredTaken {
            attribution.holdForPaste()
            Task { @MainActor [weak self] in
                guard let self, !(await clipboard.hasWebURL()) else { return }
                self.attribution?.releasePaste()
            }
        }
    }

    public func register(route: String, handler: @escaping Handler) {
        handlers[route] = handler
        openPendingIfReady()
    }

    @discardableResult
    public func handle(url: URL) -> Bool {
        guard let match = routes.match(url) else { return false }
        if url.scheme?.lowercased() == "https" { attribution?.noteOpenedURL(url) }
        guard let destination = match.destination, let route = routes.route(destination.route) else {
            recordOpened(.app, code: match.code, route: nil)
            remember(route: nil, channel: nil)
            openStart()
            return true
        }
        recordOpened(.app, code: match.code, route: route.id)
        remember(route: route.id, channel: nil)
        open(PendingLink(destination: destination, kind: .app, code: match.code))
        return true
    }

    public var canOfferPaste: Bool {
        get async {
            guard let attribution, attribution.isFirstLaunch, !state.pasteOffered, !state.deferredTaken, !pasteTaken else { return false }
            return await clipboard.hasWebURL()
        }
    }

    public func pasteOffered() {
        guard !state.pasteOffered else { return }
        update { $0.pasteOffered = true }
        record(LinkEvent(name: "link_paste_offered"))
    }

    public func receivePaste(_ text: String?) {
        guard !pasteTaken else { return }
        pasteTaken = true
        let url = text.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let match = url.flatMap { $0.scheme?.lowercased() == "https" ? routes.match($0) : nil }
        record(LinkEvent(name: "link_paste_tapped", parameters: ["matched": .bool(match != nil)]))
        guard let url, let match else {
            attribution?.releasePaste()
            return
        }
        attribution?.notePastedURL(url)
        if let destination = match.destination { takeDeferred(destination, code: match.code, channel: nil) }
    }

    public func declinePaste() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !self.pasteTaken else { return }
            self.attribution?.releasePaste()
        }
    }

    public func deliver(_ answer: Attribution?) {
        guard let answer, let destination = answer.destination else { return }
        takeDeferred(destination, code: answer.code, channel: answer.source)
    }

    public func markReady(_ need: AppRouteNeed) {
        ready.insert(need)
        if need == .onboarded { attribution?.releasePaste() }
        openPendingIfReady()
    }

    public func markReady(_ needs: Set<AppRouteNeed>) {
        for need in needs { markReady(need) }
    }

    public var facts: [String: LinkFactValue] {
        var out: [String: LinkFactValue] = [:]
        if let answer = attribution?.attribution {
            out["acq_channel"] = .string(answer.matchedBy == .organic ? "unknown" : answer.source.replacingOccurrences(of: "_", with: "-"))
            out["acq_kind"] = .string(answer.medium ?? "unknown")
            out["acq_campaign"] = .string(answer.campaign ?? "unknown")
            out["acq_matched_by"] = .string(Self.factMatchedBy(answer.matchedBy))
            if let route = answer.destination?.route { out["acq_route"] = .string(route) }
        }
        if let route = state.lastLinkRoute { out["last_link_route"] = .string(route) }
        if let channel = state.lastLinkChannel { out["last_link_channel"] = .string(channel) }
        if let at = state.lastLinkOpenedAt {
            out["days_since_link_open"] = .int(max(0, Int(now().timeIntervalSince(at) / 86_400)))
        }
        return out
    }

    static func factMatchedBy(_ matchedBy: Attribution.MatchedBy) -> String {
        switch matchedBy {
        case .playInstallReferrer: "play_referrer"
        case .openedURL: "opened_url"
        case .pastedURL: "pasted_url"
        case .appleAds: "apple_ads"
        case .organic: "none"
        }
    }

    private func takeDeferred(_ destination: AppRouteDestination, code: String?, channel: String?) {
        guard !state.deferredTaken else { return }
        update { $0.deferredTaken = true }
        attribution?.releasePaste()
        guard routes.route(destination.route) != nil else {
            recordOpened(.deferred, code: code, route: nil)
            remember(route: nil, channel: channel)
            return
        }
        open(PendingLink(destination: destination, kind: .deferred, code: code), channel: channel)
    }

    private func open(_ link: PendingLink, channel: String? = nil) {
        update { $0.pending = link }
        pendingDestination = link.destination
        if link.kind == .deferred { update { $0.lastLinkChannel = channel } }
        openPendingIfReady()
    }

    private func openPendingIfReady() {
        guard let link = state.pending, let route = routes.route(link.destination.route) else { return }
        guard let handler = handlers[route.id], route.needs.isSubset(of: ready) else { return }
        update { $0.pending = nil }
        pendingDestination = nil
        if link.kind == .deferred {
            recordOpened(.deferred, code: link.code, route: route.id)
            remember(route: route.id, channel: state.lastLinkChannel)
        }
        handler(link.destination)
    }

    private func recordOpened(_ kind: LinkOpenKind, code: String?, route: String?) {
        var parameters: [String: LinkEventValue] = ["kind": .string(kind.rawValue)]
        if let code { parameters["code"] = .string(code) }
        if let route { parameters["route"] = .string(route) } else { parameters["unknown_route"] = .bool(true) }
        record(LinkEvent(name: "link_opened", parameters: parameters))
    }

    private func remember(route: String?, channel: String?) {
        let at = now()
        update {
            $0.lastLinkRoute = route
            $0.lastLinkChannel = channel
            $0.lastLinkOpenedAt = at
        }
    }

    private func update(_ change: (inout AppLinksState) -> Void) {
        change(&state)
        storage.save(state)
    }
}
