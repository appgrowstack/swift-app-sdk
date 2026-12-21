import Foundation

@MainActor
public final class CampaignRuntime {
    public let engine: CampaignEngine
    public let screens: any CampaignScreenPresenting
    public let facts: CampaignFacts
    private let pricing: CampaignPricing
    private var choices: [String: CampaignScreenChoice] = [:]
    private var visiblePlacements: [String: String?] = [:]
    private var country: String??

    public init(engine: CampaignEngine, screens: any CampaignScreenPresenting, facts: CampaignFacts = CampaignFacts(),
                pricing: CampaignPricing = .none) {
        self.engine = engine
        self.screens = screens
        self.facts = facts
        self.pricing = pricing
        screens.onShown = { [weak self] request in self?.shown(request) }
        engine.presentScreen = { [weak self] choice in _ = await self?.present(choice) }
        screens.inlineResolver = { [weak self] placement, facts in
            guard let resolved = await self?.resolve(placement, source: nil, facts), resolved.request.screen.isInline else { return nil }
            return resolved.request
        }
        screens.visibleResolver = { [weak self] placement, source, facts in
            guard let request = await self?.peek(placement, source: source, facts), !request.screen.kind.isInline else { return nil }
            return request
        }
        facts.onChange = { [weak self] in await self?.refreshVisible() }
    }

    static let holdWaitMs = 3000

    public static let paywallDeclinesFact = "paywall_declines"

    public func register(_ placement: String, source: String? = nil, tappedAt: ContinuousClock.Instant? = nil) async
        -> CampaignPlacementResult {
        await register(placement, source: source, signal: [:], tappedAt: tappedAt)
    }

    public func register(_ placement: String, source: String? = nil, signal: [String: CampaignValue],
                         tappedAt: ContinuousClock.Instant? = nil) async
        -> CampaignPlacementResult {
        let clock = screens.clock
        let registeredAtMs = clock.nowMs()
        let sinceTapMs = Self.milliseconds(tappedAt.map { ContinuousClock.now - $0 } ?? .zero)
        let values = facts.values
        let factsMs = clock.nowMs() - registeredAtMs
        guard let (choice, request) = await resolve(placement, source: source, values, signal: signal), !request.screen.isInline else {
            return .skipped
        }
        let decidedAtMs = clock.nowMs()
        if tappedAt == nil {
            await BoundedWait.finished(within: Self.holdWaitMs, clock: clock) { [screens] in await screens.hold(request) }
        }
        return await present(choice, request, source: source, registeredAtMs: registeredAtMs, sinceTapMs: sinceTapMs, factsMs: factsMs,
                             decidedAtMs: decidedAtMs)
    }

    @discardableResult
    public func present(_ choice: CampaignScreenChoice) async -> CampaignPlacementResult {
        let registeredAtMs = screens.clock.nowMs()
        guard let request = await request(choice, source: nil, facts.values), !request.screen.isInline else { return .skipped }
        choices[Self.key(choice.placement, choice.campaign)] = choice
        return await present(choice, request, source: nil, registeredAtMs: registeredAtMs, sinceTapMs: 0, factsMs: nil,
                             decidedAtMs: registeredAtMs)
    }

    private func present(_ choice: CampaignScreenChoice, _ request: RemoteScreenRequest, source: String?, registeredAtMs: Int,
                         sinceTapMs: Int, factsMs: Int?, decidedAtMs: Int) async -> CampaignPlacementResult {
        let tappedAtMs = registeredAtMs - sinceTapMs
        let result = await screens.present(request, registeredAtMs: registeredAtMs) { [engine] presented in
            engine.screenPresented(choice, CampaignScreenMapping.presented(presented, sinceTapMs: sinceTapMs, factsMs: factsMs,
                                                                           tappedAtMs: tappedAtMs, decidedAtMs: decidedAtMs))
        }
        choices[Self.key(choice.placement, choice.campaign)] = nil
        switch result {
        case .purchased:
            await engine.screenFinished(choice, closedBy: .purchased)
            return .purchased
        case .closed:
            await engine.screenFinished(choice, closedBy: screens.lastCloseHow ?? .closeButton)
            guard let close = screens.lastPaywallClose else { return .closed }
            return await paywallClosed(close, source: source) == .purchased ? .purchased : .closed
        case .skipped:
            return .skipped
        }
    }

    public func paywallClosed(_ close: CampaignPaywallClose, source: String? = nil) async -> CampaignPlacementResult {
        guard let signal = await engine.paywallClosed(close),
              !CampaignDeclineSignal.followUpPlacements.contains(close.placement) else { return .skipped }
        return await register(signal.placement, source: source, signal: signal.props)
    }

    public func visible(_ placement: String, source: String? = nil) async {
        visiblePlacements[placement] = .some(source)
        guard let request = await peek(placement, source: source, facts.values), !request.screen.kind.isInline else { return }
        await screens.hold(request)
    }

    public func hidden(_ placement: String) {
        visiblePlacements[placement] = nil
    }

    public func refresh() async {
        country = nil
        await pricing.refresh(await storefront())
        await facts.reload()
        await engine.refresh()
        guard let set = engine.set else { return }
        let specs = CampaignScreenMapping.specs(set)
        screens.dropStale(keeping: Set(specs.values.map(\.sha256)))
        await screens.prefetch(Array(specs.values))
        await refreshVisible()
    }

    public func priceTier() async -> RemoteScreenPriceTier? {
        guard let set = engine.set else { return nil }
        return RemoteScreenPricing.tier(CampaignScreenMapping.ladder(set.priceTiers), personTier: pricing.personTier(),
                                        assignmentSource: pricing.assignmentSource, storefront: await storefront())
    }

    public func preview(_ preview: CampaignPreview) {
        engine.preview = preview
    }

    func resolve(_ placement: String, source: String?, _ values: [String: RemoteScreenFact], signal: [String: CampaignValue] = [:]) async
        -> (choice: CampaignScreenChoice, request: RemoteScreenRequest)? {
        let decision = await engine.decideScreen(placement: placement, facts: values.mapValues(CampaignScreenMapping.campaignValue), signal: signal)
        guard case .show(let choice) = decision, let request = await request(choice, source: source, values) else { return nil }
        choices[Self.key(placement, choice.campaign)] = choice
        return (choice, request)
    }

    func peek(_ placement: String, source: String?, _ values: [String: RemoteScreenFact]) async -> RemoteScreenRequest? {
        await peekChoice(placement, source: source, values)?.request
    }

    func peekChoice(_ placement: String, source: String?, _ values: [String: RemoteScreenFact], signal: [String: CampaignValue] = [:]) async
        -> (choice: CampaignScreenChoice, request: RemoteScreenRequest)? {
        let decision = await engine.peekScreen(placement: placement, facts: values.mapValues(CampaignScreenMapping.campaignValue), signal: signal)
        guard case .show(let choice) = decision, let request = await request(choice, source: source, values) else { return nil }
        return (choice, request)
    }

    func remember(_ choice: CampaignScreenChoice) {
        choices[Self.key(choice.placement, choice.campaign)] = choice
    }

    func forget(_ choice: CampaignScreenChoice) {
        choices[Self.key(choice.placement, choice.campaign)] = nil
    }

    func request(_ choice: CampaignScreenChoice, source: String?, _ values: [String: RemoteScreenFact], set given: CampaignSet? = nil,
                 offering: String? = nil) async -> RemoteScreenRequest? {
        guard let set = given ?? engine.set else { return nil }
        var values = values
        if choice.screen.facts.contains(Self.paywallDeclinesFact), values[Self.paywallDeclinesFact] == nil {
            values[Self.paywallDeclinesFact] = .int(engine.paywallDeclines)
        }
        return CampaignScreenMapping.request(choice, set: set, source: source, facts: values, personTier: pricing.personTier(),
                                             assignmentSource: pricing.assignmentSource, storefront: await storefront(), offering: offering)
    }

    private func refreshVisible() async {
        for (placement, source) in visiblePlacements {
            guard let request = await peek(placement, source: source, facts.values), !request.screen.kind.isInline else { continue }
            await screens.hold(request)
        }
    }

    func shown(_ request: RemoteScreenRequest) {
        guard let choice = choices[Self.key(request.placement, request.campaign)] else { return }
        if request.screen.kind == .paywall, let tier = request.priceTier, tier == pricing.personTier() { pricing.exposed(tier) }
        Task { @MainActor in await engine.screenShown(choice) }
    }

    private func storefront() async -> String? {
        if let country { return country }
        let read = await pricing.storefront()
        country = .some(read)
        return read
    }

    private static func key(_ placement: String, _ campaign: String?) -> String { "\(placement)\u{1F}\(campaign ?? "")" }

    static func milliseconds(_ duration: Duration) -> Int {
        max(0, Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000))
    }
}

public enum CampaignScreenMapping {
    public static func spec(_ screen: CampaignScreen) -> RemoteScreenSpec? {
        guard let kind = RemoteScreenKind(rawValue: screen.kind), let fallback = RemoteScreenFallback(screen.fallback) else { return nil }
        return RemoteScreenSpec(id: screen.id, sha256: screen.sha256, kind: kind, minHost: screen.minHost.map { [CampaignSDK.platform: $0] } ?? [:],
                                fallback: fallback, facts: screen.facts, swipeToClose: screen.swipe,
                                presentation: RemoteScreenPresentation(rawValue: screen.presentation) ?? .full, bytes: screen.bytes,
                                scriptSHA256: screen.scriptSHA256, close: screen.close.flatMap(RemoteScreenClose.init(rawValue:)),
                                dismissAfterSeconds: screen.dismissAfterSeconds)
    }

    public static func specs(_ set: CampaignSet) -> [String: RemoteScreenSpec] {
        set.screens.compactMapValues(spec)
    }

    public static func ladder(_ tiers: [CampaignPriceTier]) -> [RemoteScreenPriceTier] {
        tiers.map { RemoteScreenPriceTier(id: $0.id, offering: $0.offering, isDefault: $0.isDefault) }
    }

    public static func campaignValue(_ fact: RemoteScreenFact) -> CampaignValue {
        switch fact {
        case .string(let value): .string(value)
        case .int(let value): .int(value)
        case .double(let value): .double(value)
        case .bool(let value): .bool(value)
        case .date(let value): .int(Int((value.timeIntervalSince1970 * 1000).rounded()))
        }
    }

    public static func presented(_ presented: RemoteScreenPresented, sinceTapMs: Int, factsMs: Int?, tappedAtMs: Int,
                                 decidedAtMs: Int) -> CampaignScreenPresented {
        let since = { (at: Int?) in at.map { max(0, $0 - tappedAtMs) } }
        return CampaignScreenPresented(
            screen: presented.screen, render: CampaignScreenPresented.Render(rawValue: presented.render.rawValue) ?? .fallback,
            miss: CampaignScreenPresented.Miss(rawValue: presented.miss.rawValue) ?? .notPrepared,
            fallbackReason: presented.fallbackReason.flatMap { CampaignScreenPresented.FallbackReason(rawValue: $0.rawValue) },
            factsMs: factsMs.map { max(0, $0) }, registerMs: max(0, sinceTapMs), decideMs: max(0, decidedAtMs - tappedAtMs),
            readyMs: since(presented.readyAtMs), presentMs: since(presented.presentAtMs), presentedMs: since(presented.presentedAtMs))
    }

    public static func request(_ choice: CampaignScreenChoice, set: CampaignSet, source: String? = nil, facts: [String: RemoteScreenFact],
                               personTier: String?, assignmentSource: String?, storefront: String?, offering: String? = nil) -> RemoteScreenRequest? {
        guard let spec = spec(choice.screen) else { return nil }
        let pinned = offering ?? choice.paywall?.offering?.rawValue
        let tier = pinned == nil
            ? RemoteScreenPricing.tier(ladder(set.priceTiers), personTier: personTier, assignmentSource: assignmentSource, storefront: storefront)
            : nil
        return RemoteScreenRequest(screen: spec, screens: specs(set), placement: choice.placement, source: source,
                                   campaign: choice.campaign, priceTier: tier?.id, offering: pinned ?? tier?.offering,
                                   setVersion: choice.setVersion, assignmentSource: assignmentSource, facts: facts)
    }
}
