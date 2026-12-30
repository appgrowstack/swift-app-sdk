import Foundation
import PurchasesCore
import RulesCore

public enum PaywallOutcome: Sendable, Hashable {
    case entitled(EntitlementSource)
    case purchased(productID: String?)
    case restored
    case closed
    case skipped

    public var name: PaywallGateOutcome {
        switch self {
        case .entitled: .entitled
        case .purchased: .purchased
        case .restored: .restored
        case .closed: .closed
        case .skipped: .skipped
        }
    }
}

public enum PaywallOpenOutcome: Sendable, Hashable {
    case entitled(EntitlementSource)
    case purchased(productID: String?)
    case restored
    case closed
    case unavailable

    init(_ outcome: PaywallOutcome) {
        switch outcome {
        case .entitled(let source): self = .entitled(source)
        case .purchased(let productID): self = .purchased(productID: productID)
        case .restored: self = .restored
        case .closed: self = .closed
        case .skipped: self = .unavailable
        }
    }
}

public struct PaywallPreview: Sendable, Hashable {
    public let shown: PaywallGateDecision.Shown
    public let campaign: String?
    public let gate: PaywallGate?
    public let closeButton: Bool?

    public init(shown: PaywallGateDecision.Shown, campaign: String? = nil, gate: PaywallGate? = nil, closeButton: Bool? = nil) {
        self.shown = shown
        self.campaign = campaign
        self.gate = gate
        self.closeButton = closeButton
    }

    public var shows: Bool { shown != .nothing }

    public var isHard: Bool { gate == .purchase }
}

enum PaywallForce: Sendable, Hashable {
    case campaign(String?)
    case screen(String)
}

@MainActor
public final class Paywall {
    public static let forEntitledPlacements: Set<String> = ["subscriber_monthly"]
    public static let readyTimeout: Duration = .milliseconds(1500)
    public static let bannerVia = "banner"
    public static let debugCampaign = "_set"
    public static let entitledSettle: Duration = .milliseconds(300)

    public let runtime: CampaignRuntime
    public let entitlements: EntitlementResolver
    public let offerWindows: OfferWindows
    let purchasing: any StorePurchasing
    let presenter: any PaywallPresenting
    let record: @Sendable (RemoteScreenEvent) -> Void
    let now: @Sendable () -> Date
    private let bundledData: @Sendable () -> Data?
    private let appName: String
    public let forEntitled: Set<String>
    public var closableMinimalPlacements: Set<String> = []
    public var fallbackLegal: CampaignLegal?
    private var bundledFile: PaywallBundledFile??
    private var lastTransaction: StoreTransaction?
    private var purchaseCount = 0
    private var busy = false

    public init(runtime: CampaignRuntime, presenter: any PaywallPresenting, purchasing: any StorePurchasing, entitlements: EntitlementResolver,
                offerWindows: OfferWindows = OfferWindows(), bundled: @escaping @Sendable () -> Data? = { nil },
                appName: String = Paywall.displayName(),
                forEntitled: Set<String> = Paywall.forEntitledPlacements, now: @escaping @Sendable () -> Date = { Date() },
                record: @escaping @Sendable (RemoteScreenEvent) -> Void = { _ in }) {
        self.runtime = runtime
        self.presenter = presenter
        self.purchasing = purchasing
        self.entitlements = entitlements
        self.offerWindows = offerWindows
        self.bundledData = bundled
        self.appName = appName
        self.forEntitled = forEntitled
        self.now = now
        self.record = record
        presenter.onPurchased = { [weak self] transaction in self?.purchased(transaction) }
        let resolver = entitlements
        runtime.facts.provide("entitlement.active") { .bool(resolver.current.isPremium) }
        runtime.facts.provide("entitlement.state") { .string(resolver.current.state.rawValue) }
        runtime.facts.provide("entitlement.plan") { .string(resolver.current.plan?.rawValue ?? "") }
        runtime.facts.provide("entitlement.source") { .string(resolver.current.source.rawValue) }
    }

    public nonisolated static func displayName(_ bundle: Bundle = .main) -> String {
        (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ""
    }

    public var isPresenting: Bool { busy }

    public func register(_ placement: String, signal: [String: CampaignValue] = [:], tappedAt: ContinuousClock.Instant? = nil,
                         feature: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            let result = await self.resolve(placement, signal: signal, tappedAt: tappedAt, forced: nil)
            if result.featureCalled { feature() }
        }
    }

    @discardableResult
    public func recommend(_ placement: String, signal: [String: CampaignValue] = [:], tappedAt: ContinuousClock.Instant? = nil) async -> PaywallOutcome {
        await resolve(placement, signal: signal, tappedAt: tappedAt, forced: nil).outcome
    }

    @discardableResult
    public func open(_ placement: String, signal: [String: CampaignValue] = [:], tappedAt: ContinuousClock.Instant? = nil) async -> PaywallOpenOutcome {
        guard !busy else { return .unavailable }
        var resolution = await resolve(placement, signal: signal, tappedAt: tappedAt, forced: nil, isOpening: true)
        if resolution.outcome == .skipped, !resolution.failedToShow, !needsNoPaywall(placement) {
            resolution = await resolve(placement, signal: signal, tappedAt: tappedAt, forced: .campaign(nil), isOpening: true,
                                       alreadyPremium: resolution.alreadyPremium)
        }
        guard resolution.failedToShow || resolution.outcome == .skipped else { return PaywallOpenOutcome(resolution.outcome) }
        guard !needsNoPaywall(placement) else { return .entitled(entitlements.current.source) }
        busy = true
        defer { busy = false }
        let started = ContinuousClock.now
        guard let outcome = await showMinimal(placement, closable: true, alreadyPremium: resolution.alreadyPremium) else {
            return .unavailable
        }
        _ = finish(placement, campaign: nil, outcome: outcome, featureCalled: outcome != .closed, started: started)
        return PaywallOpenOutcome(outcome)
    }

    private func needsNoPaywall(_ placement: String) -> Bool {
        entitlements.current.isPremium && !forEntitled.contains(placement)
    }

    public func prepare(_ placement: String) async {
        guard !needsNoPaywall(placement), let request = await requestToOpen(placement),
              !request.screen.kind.isInline else { return }
        await runtime.screens.hold(request)
    }

    private func requestToOpen(_ placement: String) async -> RemoteScreenRequest? {
        let file = bundled()
        if let set = runtime.engine.set, let peeked = await runtime.peekChoice(placement, source: nil) { return await firstRequest(peeked.choice, set: set) }
        guard (runtime.engine.set ?? file?.set)?.fallbackGate(placement) == .purchase else {
            guard let choice = await runtime.engine.forcedScreen(placement: placement), let set = runtime.engine.set else { return nil }
            return await firstRequest(choice, set: set)
        }
        guard let file, let choice = file.choice(placement, params: runtime.engine.campaignParams) else { return nil }
        await presenter.seed(file.bundles)
        return await firstRequest(choice, set: file.set)
    }

    private func firstRequest(_ choice: CampaignScreenChoice, set: CampaignSet) async -> RemoteScreenRequest? {
        guard let flow = choice.flow else { return await runtime.request(choice, source: nil, set: set) }
        let first = PaywallRules.flowStep(ScreenFlowStepRequest(flow: flow, kinds: [:], windows: offerWindows.states)).to
        guard let step = first.flatMap({ flow.steps[$0] }),
              let (screen, params) = CampaignRules.screen(step.screen, set: set, params: runtime.engine.campaignParams) else { return nil }
        return await runtime.request(choice.with(screen: screen, params: params), source: nil, set: set, offering: step.sells(in: choice, set: set))
    }

    @discardableResult
    public func presentUnconditionally(_ placement: String, campaign: String? = nil) async -> PaywallOutcome {
        await resolve(placement, signal: [:], tappedAt: nil, forced: .campaign(campaign)).outcome
    }

    public var campaignSet: CampaignSet? { runtime.engine.set ?? bundled()?.set }

    public func debugPlacements() -> [String] {
        guard let set = campaignSet else { return [] }
        let named = set.campaigns.filter { $0.type == .screen }.flatMap(\.placements)
        return Array(Set(set.placements.keys).union(named)).sorted()
    }

    public func debugScreens() -> [String] {
        campaignSet?.screens.keys.sorted() ?? []
    }

    public func presentIgnoringConditions(placement: String) async {
        await presentUnconditionally(placement)
    }

    public func present(screen: String, placement: String) async {
        _ = await resolve(placement, signal: [:], tappedAt: nil, forced: .screen(screen))
    }

    public func presentationResult(_ placement: String, signal: [String: CampaignValue] = [:]) async -> PaywallPreview {
        let entitled = entitlements.current.isPremium
        if entitled && !forEntitled.contains(placement) { return PaywallPreview(shown: .nothing) }
        if let peeked = await runtime.peekChoice(placement, source: nil, signal: signal) {
            let values = peeked.choice.paywall ?? CampaignPaywall()
            let followUp = values.resolvedCloseButton == .ifFollowUp ? await hasFollowUp(placement, choice: peeked.choice) : false
            return PaywallPreview(shown: .campaign, campaign: peeked.choice.campaign, gate: values.resolvedGate,
                                  closeButton: values.showsCloseButton(followUp: followUp))
        }
        let file = bundled()
        guard (runtime.engine.set ?? file?.set)?.fallbackGate(placement) == .purchase else { return PaywallPreview(shown: .nothing) }
        if let choice = file?.choice(placement, params: runtime.engine.campaignParams) {
            let values = choice.paywall ?? CampaignPaywall()
            return PaywallPreview(shown: .bundled, campaign: choice.campaign, gate: values.resolvedGate, closeButton: values.showsCloseButton(followUp: false))
        }
        return PaywallPreview(shown: .minimal, gate: .purchase, closeButton: closableMinimalPlacements.contains(placement))
    }

    public func reportClosed(_ close: CampaignPaywallClose) async {
        guard let follow = await followUp([close]) else { return }
        _ = await runSession(follow.choice, follow.request, set: follow.set, closeButton: nil, startAt: nil, via: nil, recording: .campaign).end
    }

    struct Resolution {
        let outcome: PaywallOutcome
        let featureCalled: Bool
        var failedToShow = false
        var alreadyPremium = false
    }

    private struct Shown {
        let choice: CampaignScreenChoice
        let request: RemoteScreenRequest
        let set: CampaignSet
        let recording: PaywallSession.Recording
    }

    func resolve(_ placement: String, signal: [String: CampaignValue], tappedAt: ContinuousClock.Instant?, forced: PaywallForce?,
                 isOpening: Bool = false, alreadyPremium known: Bool? = nil) async -> Resolution {
        guard !busy else { return Resolution(outcome: .skipped, featureCalled: false) }
        busy = true
        defer { busy = false }
        let started = ContinuousClock.now
        let registeredAtMs = runtime.screens.clock.nowMs()
        let sinceTapMs = tappedAt.map { CampaignRuntime.milliseconds(started - $0) } ?? 0
        let entitlement = forced == nil ? await currentEntitlement() : Entitlement.initial
        let alreadyPremium = known ?? (forced == nil ? entitlement.isPremium : entitlements.current.isPremium)
        let closable = isOpening || closableMinimalPlacements.contains(placement)
        let file = bundled()
        let fallbackGate = (runtime.engine.set ?? file?.set)?.fallbackGate(placement) ?? .none
        let skipsEntitled = entitlement.isPremium && !forEntitled.contains(placement)
        if skipsEntitled {
            return finish(placement, campaign: nil, outcome: .entitled(entitlement.source), featureCalled: true, started: started)
        }
        var shown: Shown?
        switch forced {
        case .campaign(let campaign):
            if let set = runtime.engine.set, let choice = await runtime.engine.forcedScreen(placement: placement, campaign: campaign),
               let request = await runtime.request(choice, source: nil) {
                shown = Shown(choice: choice, request: request, set: set, recording: .campaign)
            }
        case .screen(let id):
            if let set = runtime.engine.set ?? file?.set, let (screen, params) = CampaignRules.screen(.id(id), set: set,
                                                                                                    params: runtime.engine.campaignParams) {
                let choice = CampaignScreenChoice(campaign: Self.debugCampaign, screen: screen, setVersion: set.version, placement: placement,
                                                  params: params)
                if let request = await runtime.request(choice, source: nil, set: set) {
                    shown = Shown(choice: choice, request: request, set: set, recording: .nothing)
                }
            }
        case nil: break
        }
        if forced == nil, let resolved = await runtime.resolve(placement, source: nil, signal: signal), let set = runtime.engine.set {
            shown = Shown(choice: resolved.choice, request: resolved.request, set: set, recording: .campaign)
        }
        if shown == nil, fallbackGate == .purchase, let file, let choice = file.choice(placement, params: runtime.engine.campaignParams),
           let request = await runtime.request(choice, source: nil, set: file.set) {
            await presenter.seed(file.bundles)
            shown = Shown(choice: choice, request: request, set: file.set, recording: .presentation)
        }
        guard let shown else {
            if fallbackGate == .none {
                return finish(placement, campaign: nil, outcome: .skipped, featureCalled: true, alreadyPremium: alreadyPremium, started: started)
            }
            let outcome = await showMinimal(placement, closable: closable, alreadyPremium: alreadyPremium)
            return finish(placement, campaign: nil, outcome: outcome ?? .closed, featureCalled: outcome.map { $0 != .closed } ?? false,
                          failedToShow: outcome == nil, alreadyPremium: alreadyPremium, started: started)
        }
        let watcher = watchEntitlement(alreadyPremium: alreadyPremium)
        defer { watcher.cancel() }
        let timing = PaywallSession.Timing(tappedAtMs: registeredAtMs - sinceTapMs, sinceTapMs: sinceTapMs, decidedAtMs: runtime.screens.clock.nowMs())
        let outcome = await showPaywall(shown, placement: placement, closableMinimal: closable, alreadyPremium: alreadyPremium, timing: timing)
        let gate = (shown.choice.paywall ?? CampaignPaywall()).resolvedGate
        let answered = outcome ?? (gate == .none ? .skipped : .closed)
        return finish(placement, campaign: shown.choice.campaign, outcome: answered,
                      featureCalled: PaywallRules.featureCalled(gate: gate, outcome: answered.name), failedToShow: outcome == nil,
                      alreadyPremium: alreadyPremium, started: started)
    }

    private func showPaywall(_ shown: Shown, placement: String, closableMinimal: Bool, alreadyPremium: Bool,
                             timing: PaywallSession.Timing) async -> PaywallOutcome? {
        let values = shown.choice.paywall ?? CampaignPaywall()
        let gate = values.resolvedGate
        let followUpPossible = values.resolvedCloseButton == .ifFollowUp ? await hasFollowUp(placement, choice: shown.choice) : false
        let closeButton = values.showsCloseButton(followUp: followUpPossible)
        let original = await runSession(shown.choice, shown.request, set: shown.set, closeButton: closeButton, startAt: nil, via: nil,
                                        recording: shown.recording, staysOpenWhenClosed: true, timing: timing)
        var end = original.end
        while true {
            switch end {
            case .notShown:
                if gate == .none { return nil }
                return await showMinimal(placement, closable: closableMinimal, alreadyPremium: alreadyPremium)
            case .purchased: return .purchased(productID: lastTransaction?.productID)
            case .restored: return .restored
            case .entitled: return .entitled(entitlements.current.source)
            case .removed:
                await original.session.leave()
                return .closed
            case .openOffer:
                let reopened = await openOffer(over: original.session, set: shown.set)
                switch reopened {
                case .purchased, .restored, .entitled:
                    await original.session.close()
                    end = reopened
                    continue
                case .removed:
                    end = .removed
                    continue
                default:
                    guard await original.session.reopenBase(banner: true) else {
                        if original.session.wasRemoved {
                            end = .removed
                            continue
                        }
                        await original.session.close()
                        return .closed
                    }
                    end = await original.session.run()
                    continue
                }
            case .closed(let closes):
                let follow = await followUp(closes)
                guard !original.session.wasRemoved else {
                    await original.session.close()
                    return .closed
                }
                if gate == .purchase {
                    guard let follow else {
                        await original.session.close()
                        return .closed
                    }
                    let result = await runSession(follow.choice, follow.request, set: follow.set, closeButton: nil, startAt: nil, via: nil,
                                                  recording: .campaign).end
                    switch result {
                    case .purchased, .restored, .entitled:
                        await original.session.close()
                        end = result
                    case .removed:
                        await original.session.close()
                        return .closed
                    default:
                        guard await original.session.reopenBase(banner: true) else {
                            await original.session.close()
                            return .closed
                        }
                        end = await original.session.run()
                    }
                    continue
                }
                await original.session.close()
                guard let follow else { return .closed }
                let result = await runSession(follow.choice, follow.request, set: follow.set, closeButton: nil, startAt: nil, via: nil,
                                              recording: .campaign).end
                switch result {
                case .purchased: return .purchased(productID: lastTransaction?.productID)
                case .restored: return .restored
                case .entitled: return .entitled(entitlements.current.source)
                default: return .closed
                }
            }
        }
    }

    private func openOffer(over session: PaywallSession, set: CampaignSet) async -> PaywallSession.End {
        guard let window = offerWindows.all.first(where: { $0.state == .open }) else { return .closed([]) }
        for campaign in set.campaigns where campaign.type == .screen {
            guard let flow = campaign.flow, let stepID = flow.step(offer: window.offerID), let step = flow.steps[stepID],
                  let (screen, params) = CampaignRules.screen(step.screen, set: set, params: runtime.engine.campaignParams) else { continue }
            let choice = CampaignScreenChoice(campaign: campaign.id, screen: screen, setVersion: set.version, placement: session.placement,
                                              params: params, paywall: campaign.paywall, flow: flow)
            guard let request = await runtime.request(choice, source: nil, set: set) else { continue }
            return await runSession(choice, request, set: set, closeButton: nil, startAt: stepID, via: Self.bannerVia, recording: .continued).end
        }
        return .closed([])
    }

    private func runSession(_ choice: CampaignScreenChoice, _ request: RemoteScreenRequest, set: CampaignSet, closeButton: Bool?, startAt: String?,
                            via: String?, recording: PaywallSession.Recording, staysOpenWhenClosed: Bool = false,
                            timing: PaywallSession.Timing? = nil)
        async -> (session: PaywallSession, end: PaywallSession.End) {
        let values = choice.paywall ?? CampaignPaywall()
        let session = PaywallSession(paywall: self, choice: choice, set: set, firstRequest: request,
                                     closeButton: closeButton ?? values.showsCloseButton(followUp: false), recording: recording, timing: timing)
        guard await session.start(at: startAt, via: via) else { return (session, session.leftBeforeItOpened ? .closed([]) : .notShown) }
        let end = await session.run()
        if case .closed = end, !staysOpenWhenClosed { await session.close() }
        return (session, end)
    }

    @discardableResult
    func recordDeclines(_ closes: [CampaignPaywallClose]) async -> (close: CampaignPaywallClose, signal: CampaignDeclineSignal)? {
        var last: (close: CampaignPaywallClose, signal: CampaignDeclineSignal)?
        for close in closes {
            if let signal = await runtime.engine.paywallClosed(close) { last = (close, signal) }
        }
        return last
    }

    private func followUp(_ closes: [CampaignPaywallClose]) async -> (choice: CampaignScreenChoice, request: RemoteScreenRequest, set: CampaignSet)? {
        guard let (close, signal) = await recordDeclines(closes),
              !CampaignDeclineSignal.followUpPlacements.contains(close.placement),
              let resolved = await runtime.resolve(signal.placement, source: nil, signal: signal.props),
              let set = runtime.engine.set else { return nil }
        return (resolved.choice, resolved.request, set)
    }

    func hasFollowUp(_ placement: String, choice: CampaignScreenChoice) async -> Bool {
        let close = CampaignPaywallClose(placement: placement, campaign: choice.campaign, screen: choice.screen.id, outcome: .declined, seconds: 0,
                                         via: .closeButton)
        guard let signal = close.signal else { return false }
        return await runtime.peekChoice(signal.placement, source: nil, signal: signal.props) != nil
    }

    private func showMinimal(_ placement: String, closable: Bool, alreadyPremium: Bool) async -> PaywallOutcome? {
        if !alreadyPremium, entitlements.current.isPremium { return .entitled(entitlements.current.source) }
        let model = MinimalPaywallModel(appName: appName, legal: campaignSet?.legal ?? fallbackLegal, purchasing: purchasing,
                                        entitlements: entitlements)
        model.closable = closable
        model.onPurchased = { [weak self] transaction in self?.purchased(transaction) }
        guard let handle = await presenter.openMinimal(model) else { return nil }
        let watcher = watchEntitlement(alreadyPremium: alreadyPremium)
        defer { watcher.cancel() }
        let end = await presenter.waitStep(handle)
        await presenter.closeStep(handle)
        switch end {
        case .purchased: return .purchased(productID: lastTransaction?.productID)
        case .restored: return .restored
        case .entitled: return .entitled(entitlements.current.source)
        default: return .closed
        }
    }

    private func currentEntitlement() async -> Entitlement {
        if let ready = await entitlements.ready(timeout: Self.readyTimeout) { return ready }
        if let store = await purchasing.storeEntitlement(), store.expiresAt.map({ $0 > now() }) ?? true {
            return Entitlement(isPremium: true, state: .active, productID: store.productID, expiresAt: store.expiresAt, source: .local)
        }
        return entitlements.current
    }

    private func watchEntitlement(alreadyPremium: Bool) -> Task<Void, Never> {
        guard !alreadyPremium else { return Task {} }
        let updates = entitlements.updates
        let purchasesBefore = purchaseCount
        return Task { @MainActor [weak self] in
            await self?.interruptWhilePremium(purchasesBefore: purchasesBefore)
            for await entitlement in updates where entitlement.isPremium {
                await self?.interruptWhilePremium(purchasesBefore: purchasesBefore)
            }
        }
    }

    private func interruptWhilePremium(purchasesBefore: Int) async {
        while entitlements.current.isPremium {
            try? await Task.sleep(for: Self.entitledSettle)
            guard !Task.isCancelled, purchaseCount == purchasesBefore else { return }
            if entitlements.isPurchasing { continue }
            presenter.interruptSteps(.entitled)
        }
    }

    func bundled() -> PaywallBundledFile? {
        if let bundledFile { return bundledFile }
        let file = bundledData().flatMap { PaywallBundledFile.load($0, registry: runtime.engine.registry, keys: runtime.engine.signingKeys) }
        bundledFile = .some(file)
        return file
    }

    private func purchased(_ transaction: StoreTransaction) {
        lastTransaction = transaction
        purchaseCount += 1
        guard let set = runtime.engine.set else { return }
        let open = offerWindows.all.filter { $0.state == .open }
        Task { [offerWindows] in
            for window in open {
                guard let offer = set.offer(window.offerID), let offering = offer.offering, let packages = set.catalog.packages(offering) else { continue }
                await offerWindows.use(offer, packages: packages, transaction: transaction)
            }
        }
    }

    private func finish(_ placement: String, campaign: String?, outcome: PaywallOutcome, featureCalled: Bool, failedToShow: Bool = false,
                        alreadyPremium: Bool = false, started: ContinuousClock.Instant) -> Resolution {
        var props: [String: JSONValue] = [
            "placement": .string(placement), "outcome": .string(outcome.name.rawValue), "feature_called": .bool(featureCalled),
            "ms": .int(CampaignRuntime.milliseconds(ContinuousClock.now - started)),
        ]
        props["campaign"] = campaign.map(JSONValue.string)
        record(RemoteScreenEvent(name: "paywall_gate_resolved", props: props))
        return Resolution(outcome: outcome, featureCalled: featureCalled, failedToShow: failedToShow, alreadyPremium: alreadyPremium)
    }
}

private extension ScreenFlowStep {
    func sells(in choice: CampaignScreenChoice, set: CampaignSet) -> String? {
        (offer.flatMap(set.offer)?.offering ?? offering ?? choice.paywall?.offering)?.rawValue
    }
}

@MainActor
final class PaywallSession {
    enum End: Sendable, Hashable {
        case purchased, restored, entitled, openOffer, notShown, removed
        case closed([CampaignPaywallClose])
    }

    enum Recording {
        case campaign, continued, presentation, nothing
    }

    struct Timing {
        let tappedAtMs: Int
        let sinceTapMs: Int
        let decidedAtMs: Int
    }

    private struct Step {
        let id: String
        var handle: PaywallStepHandle
        var request: RemoteScreenRequest
        var ended = false
    }

    unowned let paywall: Paywall
    let choice: CampaignScreenChoice
    let set: CampaignSet
    let firstRequest: RemoteScreenRequest
    let closeButton: Bool
    let recording: Recording
    private var timing: Timing?
    private var stack: [Step] = []
    private var kinds: [String: RemoteScreenKind] = [:]
    private var shownOnce = false
    private var closedBy = RemoteScreenCloseHow.closeButton
    private var closes: [CampaignPaywallClose] = []
    private var expiry: Task<Void, Never>?
    private(set) var leftBeforeItOpened = false

    init(paywall: Paywall, choice: CampaignScreenChoice, set: CampaignSet, firstRequest: RemoteScreenRequest, closeButton: Bool, recording: Recording,
         timing: Timing?) {
        self.paywall = paywall
        self.choice = choice
        self.set = set
        self.firstRequest = firstRequest
        self.closeButton = closeButton
        self.recording = recording
        self.timing = timing
        if let flow = choice.flow {
            for (id, step) in flow.steps {
                if let (screen, _) = CampaignRules.screen(step.screen, set: set, params: paywall.runtime.engine.campaignParams) {
                    kinds[id] = RemoteScreenKind(rawValue: screen.kind)
                }
            }
        }
    }

    var placement: String { choice.placement }

    private var presenter: any PaywallPresenting { paywall.presenter }

    private var values: CampaignPaywall { choice.paywall ?? CampaignPaywall() }

    func start(at stepID: String?, via: String?) async -> Bool {
        guard let flow = choice.flow else {
            var request = firstRequest
            request.paywall = context(stepID: nil, step: nil, offer: nil)
            guard let handle = await open(request) else { return false }
            stack = [Step(id: "", handle: handle, request: request)]
            await markShown(request, params: choice.params)
            return true
        }
        let answer: ScreenFlowStepAnswer
        if let stepID {
            answer = ScreenFlowStepAnswer(refused: false, to: stepID, skipped: [], presentation: .replace, stack: [stepID], campaignResult: nil)
        } else {
            answer = PaywallRules.flowStep(ScreenFlowStepRequest(flow: flow, kinds: kinds, windows: paywall.offerWindows.states))
        }
        guard let to = answer.to, to != ScreenFlow.end else { return false }
        return await show(to, presentation: .replace, from: nil, via: via)
    }

    func run() async -> End {
        while let top = stack.last {
            let end = await presenter.waitStep(top.handle)
            if wasRemoved { return await endRemoved(end) }
            switch end {
            case .entitled:
                await close()
                return .entitled
            case .personChanged:
                await leave()
                return .closed([])
            case .openOffer:
                return .openOffer
            case .closed(let how):
                closedBy = how
                endStep(stack.count - 1)
            case .next:
                closedBy = .action
            default:
                break
            }
            guard let flow = choice.flow else {
                switch end {
                case .closed: return .closed(takeCloses())
                case .purchased:
                    await close(.purchased)
                    return .purchased
                case .restored:
                    await close(.purchased)
                    return .restored
                default: continue
                }
            }
            let input: ScreenFlowInput = switch end {
            case .closed: .sdk(.close)
            case .purchased: .sdk(.purchased)
            case .restored: .sdk(.restored)
            case .failed: .sdk(.failed)
            case .expired: .sdk(.expired)
            case .next(let name): .bridge(name)
            case .openOffer, .entitled, .personChanged: .sdk(.close)
            }
            let answer = PaywallRules.flowStep(ScreenFlowStepRequest(flow: flow, kinds: kinds, windows: paywall.offerWindows.states,
                                                                    stack: stack.map(\.id), result: input))
            if answer.refused { continue }
            guard let to = answer.to, let presentation = answer.presentation else { continue }
            if presentation == .close {
                if answer.campaignResult == .purchased {
                    await close(.purchased)
                    return end == .restored ? .restored : .purchased
                }
                await closeAbove(0)
                endStep(0)
                return .closed(takeCloses())
            }
            if !(await show(to, presentation: presentation, from: top.id, via: input.name)) {
                if wasRemoved { return await endRemoved(end) }
                await close()
                await paywall.recordDeclines(takeCloses())
                return .closed([])
            }
        }
        return .closed([])
    }

    var wasRemoved: Bool {
        stack.contains { $0.handle.removal?.wasRemoved == true }
    }

    private func endRemoved(_ end: PaywallStepEnd) async -> End {
        switch end {
        case .purchased:
            await close(.purchased)
            return .purchased
        case .restored:
            await close(.purchased)
            return .restored
        case .entitled:
            await close()
            return .entitled
        default:
            await leave()
            return .removed
        }
    }

    func reopenBase(banner: Bool) async -> Bool {
        guard var base = stack.first else { return false }
        await closeAbove(0)
        var request = base.request
        let window = banner ? paywall.offerWindows.all.first(where: { $0.state == .open }) : nil
        var context = request.paywall ?? self.context(stepID: nil, step: nil, offer: nil)
        let next = context.step?.next ?? []
        context.step = RemoteScreenFlowStep(next: next, offerBanner: window != nil)
        context.offer = window.map { RemoteScreenOffer($0, at: paywall.now()) }
        request.paywall = context
        guard await presenter.reopenStep(base.handle, with: request) else { return false }
        base.request = request
        base.ended = false
        stack = [base]
        return true
    }

    func leave() async {
        expiry?.cancel()
        guard let base = stack.first else { return }
        await presenter.leaveStep(base.handle)
        stack = []
        paywall.runtime.forget(choice)
    }

    func close(_ how: RemoteScreenCloseHow? = nil) async {
        if stack.contains(where: { presenter.leftWithThePerson($0.handle) }) { return await leave() }
        expiry?.cancel()
        guard let base = stack.first else { return }
        await presenter.closeStep(base.handle)
        stack = []
        if shownOnce, recording == .campaign || (recording == .continued && how == .purchased) {
            await paywall.runtime.engine.screenFinished(choice, closedBy: how ?? closedBy)
        }
        paywall.runtime.forget(choice)
    }

    private func closeAbove(_ index: Int) async {
        guard stack.count > index + 1 else { return }
        for dropped in stack.indices.reversed() where dropped > index { endStep(dropped) }
        await presenter.closeStep(stack[index + 1].handle)
        stack = Array(stack[...index])
    }

    private func endStep(_ index: Int) {
        guard stack.indices.contains(index), !stack[index].ended else { return }
        stack[index].ended = true
        if let close = presenter.endStep(stack[index].handle) { closes.append(close) }
    }

    private func takeCloses() -> [CampaignPaywallClose] {
        defer { closes = [] }
        return closes
    }

    private func show(_ stepID: String, presentation: ScreenFlowPresentation, from: String?, via: String?) async -> Bool {
        guard let flow = choice.flow, let step = flow.steps[stepID],
              let (screen, params) = CampaignRules.screen(step.screen, set: set, params: paywall.runtime.engine.campaignParams) else { return false }
        let offer = step.offer.flatMap(set.offer)
        var window: OfferWindow?
        if let offer {
            window = paywall.offerWindows.window(offer.id)
            if window == nil, let started = await paywall.offerWindows.start(offer) {
                window = started
                paywall.record(RemoteScreenEvent(name: "offer_window_started", props: [
                    "offer": .string(offer.id), "ends_at": .int(Int((started.endsAt.timeIntervalSince1970 * 1000).rounded())),
                    "campaign": .string(choice.campaign), "flow_step": .string(stepID),
                ]))
            }
        }
        let offering = step.sells(in: choice, set: set)
        let stepChoice = choice.with(screen: screen, params: params)
        guard var request = await paywall.runtime.request(stepChoice, source: nil, set: set, offering: offering) else { return false }
        let next = Set(step.next.keys).subtracting(ScreenFlowResult.allCases.map(\.rawValue))
        request.paywall = context(stepID: stepID, step: RemoteScreenFlowStep(next: next), offer: offer)
        request.paywall?.offer = window.map { RemoteScreenOffer($0, at: paywall.now()) }
        let handle: PaywallStepHandle?
        switch presentation {
        case .pop:
            guard let index = stack.firstIndex(where: { $0.id == stepID }) else { return false }
            await closeAbove(index)
            guard await presenter.reopenStep(stack[index].handle, with: request) else { return false }
            stack[index].request = request
            stack[index].ended = false
            handle = stack[index].handle
        case .overlay:
            handle = await open(request)
            if let handle { stack.append(Step(id: stepID, handle: handle, request: request)) }
        case .replace, .close:
            if let base = stack.first {
                await closeAbove(0)
                endStep(0)
                let timing = takeTiming()
                handle = await presenter.replaceStep(base.handle, with: request) { [weak self] presented in self?.presented(presented, timing) }
            } else {
                handle = await open(request)
            }
            if let handle { stack = [Step(id: stepID, handle: handle, request: request)] }
        }
        guard handle != nil else { return false }
        await markShown(request, params: params)
        var props: [String: JSONValue] = ["campaign": .string(choice.campaign), "placement": .string(placement), "flow_step": .string(stepID),
                                          "screen": .string(request.screen.id)]
        props["from_step"] = from.map(JSONValue.string)
        props["via"] = via.map(JSONValue.string)
        paywall.record(RemoteScreenEvent(name: "paywall_step_shown", props: props))
        armExpiry(window, stepID: stepID)
        return true
    }

    private func markShown(_ request: RemoteScreenRequest, params: [String]) async {
        let isFirst = !shownOnce
        shownOnce = true
        guard recording != .nothing else { return }
        params.forEach(paywall.runtime.engine.campaignParams.expose)
        guard recording == .campaign else { return }
        paywall.runtime.exposePrice(request)
        if isFirst { await paywall.runtime.engine.screenShown(choice.exposing([])) }
    }

    private func open(_ request: RemoteScreenRequest) async -> PaywallStepHandle? {
        let registeredAtMs = paywall.runtime.screens.clock.nowMs()
        let timing = takeTiming()
        let handle = await presenter.openStep(request, registeredAtMs: registeredAtMs) { [weak self] presented in self?.presented(presented, timing) }
        leftBeforeItOpened = handle == nil && request.screen.surface != nil && request.personTurn != paywall.runtime.screens.personTurn
        return handle
    }

    private func takeTiming() -> Timing {
        defer { timing = nil }
        let nowMs = paywall.runtime.screens.clock.nowMs()
        return timing ?? Timing(tappedAtMs: nowMs, sinceTapMs: 0, decidedAtMs: nowMs)
    }

    private func presented(_ presented: RemoteScreenPresented, _ timing: Timing) {
        guard recording != .nothing else { return }
        paywall.runtime.engine.screenPresented(choice, CampaignScreenMapping.presented(presented, sinceTapMs: timing.sinceTapMs, factsMs: nil,
                                                                                         tappedAtMs: timing.tappedAtMs, decidedAtMs: timing.decidedAtMs))
    }

    private func armExpiry(_ window: OfferWindow?, stepID: String) {
        expiry?.cancel()
        guard let window, window.state == .open else { return }
        let seconds = window.endsAt.timeIntervalSince(paywall.now())
        expiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, seconds)))
            guard !Task.isCancelled, let self, self.stack.last?.id == stepID else { return }
            self.presenter.interruptSteps(.expired)
        }
    }

    private func context(stepID: String?, step: RemoteScreenFlowStep?, offer: CampaignTimedOffer?) -> RemoteScreenPaywallContext {
        RemoteScreenPaywallContext(gate: values.resolvedGate, closeButtonSetting: values.resolvedCloseButton, closeButton: closeButton,
                                   flowStep: stepID, step: step, purchaseOption: offer?.purchaseOption)
    }
}
