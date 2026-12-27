import Foundation
import PurchasesCore

public enum PaywallGate: String, Sendable, Hashable, CaseIterable {
    case purchase, none
}

public enum PaywallCloseButton: String, Sendable, Hashable, CaseIterable {
    case always, never
    case ifFollowUp = "if_follow_up"
}

public enum PaywallGateOutcome: String, Sendable, Hashable, CaseIterable {
    case entitled, purchased, restored, closed, skipped
}

public struct CampaignPaywall: Sendable, Hashable {
    public var gate: PaywallGate?
    public var closeButton: PaywallCloseButton?
    public var offering: OfferingID?

    public init(gate: PaywallGate? = nil, closeButton: PaywallCloseButton? = nil, offering: OfferingID? = nil) {
        self.gate = gate
        self.closeButton = closeButton
        self.offering = offering
    }

    public static let minimal = CampaignPaywall(gate: .purchase, closeButton: .never, offering: "default")

    public static let closableMinimal = CampaignPaywall(gate: .purchase, closeButton: .always, offering: "default")

    public var resolvedGate: PaywallGate { gate ?? .none }

    public var resolvedCloseButton: PaywallCloseButton { closeButton ?? .always }

    public func showsCloseButton(followUp: Bool) -> Bool {
        switch resolvedCloseButton {
        case .always: true
        case .never: false
        case .ifFollowUp: followUp
        }
    }
}

public struct PaywallShownResult: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case purchased, restored, closed
        case entitledWhileShown = "entitled_while_shown"
        case screenFailed = "screen_failed"
    }

    public enum FollowUp: String, Sendable, Hashable {
        case purchased, closed
    }

    public enum Minimal: String, Sendable, Hashable {
        case purchased, restored
        case entitledWhileShown = "entitled_while_shown"
    }

    public var kind: Kind
    public var followUp: FollowUp?
    public var minimal: Minimal?
    public var minimalClosed = false

    public init(_ kind: Kind, followUp: FollowUp? = nil, minimal: Minimal? = nil) {
        self.kind = kind
        self.followUp = followUp
        self.minimal = minimal
    }
}

public struct PaywallGateInput: Sendable, Hashable {
    public var entitled: Bool
    public var fallbackGate: PaywallGate
    public var forEntitled: Bool
    public var campaign: CampaignPaywall?
    public var bundled: CampaignPaywall?
    public var followUp: Bool
    public var result: PaywallShownResult?
    public var minimalClosable = false

    public init(entitled: Bool, fallbackGate: PaywallGate = .none, forEntitled: Bool = false, campaign: CampaignPaywall?,
                bundled: CampaignPaywall? = nil, followUp: Bool = false, result: PaywallShownResult? = nil) {
        self.entitled = entitled
        self.fallbackGate = fallbackGate
        self.forEntitled = forEntitled
        self.campaign = campaign
        self.bundled = bundled
        self.followUp = followUp
        self.result = result
    }
}

public struct PaywallGateDecision: Sendable, Hashable {
    public enum Shown: String, Sendable, Hashable {
        case nothing, campaign, bundled, minimal
    }

    public enum FollowUp: String, Sendable, Hashable {
        case none
        case overOriginal = "over_original"
        case afterClose = "after_close"
    }

    public var shown: Shown
    public var gate: PaywallGate?
    public var closeButtonShown: Bool?
    public var backCloses: Bool?
    public var followUp: FollowUp
    public var backToOriginal: Bool
    public var featureCalled: Bool
    public var outcome: PaywallGateOutcome?
}

public enum PaywallRules {
    public static func gate(_ input: PaywallGateInput) -> PaywallGateDecision {
        let nothing = { (outcome: PaywallGateOutcome) in
            PaywallGateDecision(shown: .nothing, gate: nil, closeButtonShown: nil, backCloses: nil, followUp: .none, backToOriginal: false,
                                featureCalled: true, outcome: outcome)
        }
        if input.entitled && !input.forEntitled { return nothing(.entitled) }
        let shown: PaywallGateDecision.Shown
        let values: CampaignPaywall
        if let campaign = input.campaign {
            (shown, values) = (.campaign, campaign)
        } else if input.fallbackGate == .none {
            return nothing(.skipped)
        } else if let bundled = input.bundled {
            (shown, values) = (.bundled, bundled)
        } else {
            (shown, values) = (.minimal, input.minimalClosable ? .closableMinimal : .minimal)
        }
        let gate = values.resolvedGate
        let close = values.showsCloseButton(followUp: input.followUp)
        var base = PaywallGateDecision(shown: shown, gate: gate, closeButtonShown: close, backCloses: close, followUp: .none, backToOriginal: false,
                                       featureCalled: false, outcome: nil)
        guard let result = input.result else { return base }
        switch result.kind {
        case .purchased:
            base.featureCalled = true
            base.outcome = .purchased
        case .restored:
            base.featureCalled = true
            base.outcome = .restored
        case .entitledWhileShown:
            base.featureCalled = true
            base.outcome = .entitled
        case .screenFailed:
            if gate == .none {
                base.featureCalled = true
                base.outcome = .skipped
                return base
            }
            base.shown = .minimal
            base.closeButtonShown = input.minimalClosable
            base.backCloses = input.minimalClosable
            if result.minimalClosed {
                base.outcome = .closed
                return base
            }
            guard let minimal = result.minimal else { return base }
            base.featureCalled = true
            base.outcome = switch minimal {
            case .purchased: .purchased
            case .restored: .restored
            case .entitledWhileShown: .entitled
            }
        case .closed:
            let followUp: PaywallGateDecision.FollowUp = input.followUp && result.followUp != nil
                ? (gate == .purchase ? .overOriginal : .afterClose) : .none
            base.followUp = followUp
            if followUp != .none, result.followUp == .purchased {
                base.featureCalled = true
                base.outcome = .purchased
            } else if gate == .none {
                base.featureCalled = true
                base.outcome = .closed
            } else if followUp != .none {
                base.backToOriginal = true
            } else {
                base.outcome = .closed
            }
        }
        return base
    }

    public static func featureCalled(gate: PaywallGate, outcome: PaywallGateOutcome) -> Bool {
        outcome != .closed || gate == .none
    }

    public static func flowStep(_ request: ScreenFlowStepRequest) -> ScreenFlowStepAnswer {
        guard let flow = request.flow else {
            return ScreenFlowStepAnswer(refused: true, to: nil, skipped: [], presentation: nil, stack: request.stack, campaignResult: nil)
        }
        return flow.advance(request)
    }
}

public struct ScreenFlowStep: Sendable, Hashable {
    public var screen: CampaignScreenRef
    public var offering: OfferingID?
    public var offer: String?
    public var next: [String: String]

    public init(screen: CampaignScreenRef, offering: OfferingID? = nil, offer: String? = nil, next: [String: String] = [:]) {
        self.screen = screen
        self.offering = offering
        self.offer = offer
        self.next = next
    }
}

public struct ScreenFlow: Sendable, Hashable {
    public static let end = "end"
    public static let maxSteps = 12

    public var start: String
    public var steps: [String: ScreenFlowStep]

    public init(start: String, steps: [String: ScreenFlowStep]) {
        self.start = start
        self.steps = steps
    }

    public var ids: [String] { steps.keys.sorted() }

    public func step(offer: String) -> String? {
        ids.first { steps[$0]?.offer == offer }
    }
}

public enum ScreenFlowResult: String, Sendable, Hashable, CaseIterable {
    case close, purchased, restored, failed, expired
}

public enum ScreenFlowInput: Sendable, Hashable {
    case sdk(ScreenFlowResult)
    case bridge(String)

    public var name: String {
        switch self {
        case .sdk(let result): result.rawValue
        case .bridge(let name): name
        }
    }
}

public enum ScreenFlowPresentation: String, Sendable, Hashable {
    case replace, overlay, pop, close
}

public enum ScreenFlowCampaignResult: String, Sendable, Hashable {
    case purchased, closed
}

public struct ScreenFlowStepRequest: Sendable, Hashable {
    public var flow: ScreenFlow?
    public var kinds: [String: RemoteScreenKind]
    public var windows: [String: OfferWindowState]
    public var stack: [String]
    public var result: ScreenFlowInput?

    public init(flow: ScreenFlow?, kinds: [String: RemoteScreenKind] = [:], windows: [String: OfferWindowState] = [:], stack: [String] = [],
                result: ScreenFlowInput? = nil) {
        self.flow = flow
        self.kinds = kinds
        self.windows = windows
        self.stack = stack
        self.result = result
    }
}

public struct ScreenFlowStepAnswer: Sendable, Hashable {
    public var refused: Bool
    public var to: String?
    public var skipped: [String]
    public var presentation: ScreenFlowPresentation?
    public var stack: [String]
    public var campaignResult: ScreenFlowCampaignResult?
}

public enum FlowCheckName: String, Sendable, Hashable, CaseIterable {
    case tooManySteps = "flow.too_many_steps"
    case unknownStart = "flow.unknown_start"
    case unknownTarget = "flow.unknown_target"
    case unreachableStep = "flow.unreachable_step"
    case noEnd = "flow.no_end"
    case unknownOffer = "flow.unknown_offer"
    case offerTwice = "flow.offer_twice"
    case offeringMismatch = "flow.offering_mismatch"
}

public struct FlowCheckProblem: Sendable, Hashable {
    public var check: FlowCheckName
    public var step: String?

    public init(check: FlowCheckName, step: String?) {
        self.check = check
        self.step = step
    }
}

extension ScreenFlow {
    static func isBridgeName(_ text: String) -> Bool {
        guard let first = text.first, ("a"..."z").contains(first), text.count <= 32 else { return false }
        return text.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }

    func target(of step: ScreenFlowStep, _ result: String) -> String {
        if let target = step.next[result] { return target }
        if result == ScreenFlowResult.expired.rawValue { return step.next[ScreenFlowResult.close.rawValue] ?? Self.end }
        return Self.end
    }

    public func advance(_ request: ScreenFlowStepRequest) -> ScreenFlowStepAnswer {
        let refused = ScreenFlowStepAnswer(refused: true, to: nil, skipped: [], presentation: nil, stack: request.stack, campaignResult: nil)
        let current = request.stack.last
        let wanted: String
        var resultName: String?
        if let result = request.result, let current {
            guard let step = steps[current] else { return refused }
            if case .bridge(let name) = result {
                guard Self.isBridgeName(name), ScreenFlowResult(rawValue: name) == nil, step.next[name] != nil else { return refused }
            }
            resultName = result.name
            wanted = target(of: step, result.name)
        } else {
            wanted = start
        }
        var skipped: [String] = []
        var to = wanted
        while to != Self.end, !skipped.contains(to), let step = steps[to], let offer = step.offer,
              let window = request.windows[offer], window == .used || window == .expired {
            skipped.append(to)
            to = target(of: step, ScreenFlowResult.close.rawValue)
        }
        if to == Self.end {
            let bought = resultName == ScreenFlowResult.purchased.rawValue || resultName == ScreenFlowResult.restored.rawValue
            return ScreenFlowStepAnswer(refused: false, to: to, skipped: skipped, presentation: .close, stack: [],
                                        campaignResult: bought ? .purchased : .closed)
        }
        if let below = request.stack.firstIndex(of: to) {
            return ScreenFlowStepAnswer(refused: false, to: to, skipped: skipped, presentation: .pop, stack: Array(request.stack[...below]),
                                        campaignResult: nil)
        }
        let kind = request.kinds[to] ?? .fullscreen
        if !request.stack.isEmpty, kind == .sheet || kind == .modal {
            return ScreenFlowStepAnswer(refused: false, to: to, skipped: skipped, presentation: .overlay, stack: request.stack + [to],
                                        campaignResult: nil)
        }
        return ScreenFlowStepAnswer(refused: false, to: to, skipped: skipped, presentation: .replace, stack: [to], campaignResult: nil)
    }

    public func check(offers: [CampaignTimedOffer], otherOfferSteps: [String] = []) -> [FlowCheckProblem] {
        var out: [FlowCheckProblem] = []
        let ids = self.ids
        if ids.count > Self.maxSteps { out.append(FlowCheckProblem(check: .tooManySteps, step: nil)) }
        if steps[start] == nil { out.append(FlowCheckProblem(check: .unknownStart, step: nil)) }
        var seenOffers = Set(otherOfferSteps)
        for id in ids {
            guard let step = steps[id] else { continue }
            for target in step.next.values.sorted() where target != Self.end && steps[target] == nil {
                out.append(FlowCheckProblem(check: .unknownTarget, step: id))
            }
            guard let offerID = step.offer else { continue }
            if let offer = offers.first(where: { $0.id == offerID }), offer.windowMinutes != nil {
                if let offering = step.offering, offering != offer.offering { out.append(FlowCheckProblem(check: .offeringMismatch, step: id)) }
            } else {
                out.append(FlowCheckProblem(check: .unknownOffer, step: id))
            }
            if seenOffers.contains(offerID) { out.append(FlowCheckProblem(check: .offerTwice, step: id)) }
            seenOffers.insert(offerID)
        }
        let edges = { (id: String) -> Set<String> in
            let next = self.steps[id]?.next ?? [:]
            var targets = Set(next.values)
            for result in ScreenFlowResult.allCases where result != .expired && next[result.rawValue] == nil { targets.insert(Self.end) }
            return targets
        }
        var reached: Set<String> = []
        var queue = [start]
        while let id = queue.popLast() {
            guard steps[id] != nil, reached.insert(id).inserted else { continue }
            queue.append(contentsOf: edges(id))
        }
        for id in ids where !reached.contains(id) { out.append(FlowCheckProblem(check: .unreachableStep, step: id)) }
        var endsAt: Set<String> = []
        var grew = true
        while grew {
            grew = false
            for id in ids where !endsAt.contains(id) && edges(id).contains(where: { $0 == Self.end || endsAt.contains($0) }) {
                endsAt.insert(id)
                grew = true
            }
        }
        for id in ids where reached.contains(id) && !endsAt.contains(id) { out.append(FlowCheckProblem(check: .noEnd, step: id)) }
        return out
    }
}

public struct CampaignTimedOffer: Sendable, Hashable {
    public struct StoreOffer: Sendable, Hashable {
        public var ios: String?
        public var android: String?

        public init(ios: String? = nil, android: String? = nil) {
            self.ios = ios
            self.android = android
        }
    }

    public var id: String
    public var offering: OfferingID?
    public var windowMinutes: Int?
    public var storeOffer: StoreOffer?

    public init(id: String, offering: OfferingID? = nil, windowMinutes: Int? = nil, storeOffer: StoreOffer? = nil) {
        self.id = id
        self.offering = offering
        self.windowMinutes = windowMinutes
        self.storeOffer = storeOffer
    }

    public var purchaseOption: PurchaseOption? {
        if let ios = storeOffer?.ios { return .promotional(offerID: ios) }
        return nil
    }
}

public enum OfferWindowState: String, Sendable, Hashable, Codable, CaseIterable {
    case open, used, expired
}

public struct OfferWindow: Sendable, Hashable, Codable {
    public var offerID: String
    public var startedAt: Date
    public var endsAt: Date
    public var state: OfferWindowState
    public var usedAt: Date?

    public init(offerID: String, startedAt: Date, endsAt: Date, state: OfferWindowState = .open, usedAt: Date? = nil) {
        self.offerID = offerID
        self.startedAt = startedAt
        self.endsAt = endsAt
        self.state = state
        self.usedAt = usedAt
    }

    public init?(json object: [String: Any]) {
        guard let offerID = object["offer_id"] as? String, let started = (object["started_at"] as? NSNumber)?.doubleValue,
              let ends = (object["ends_at"] as? NSNumber)?.doubleValue,
              let state = (object["state"] as? String).flatMap(OfferWindowState.init(rawValue:)) else { return nil }
        self.init(offerID: offerID, startedAt: Date(timeIntervalSince1970: started / 1000), endsAt: Date(timeIntervalSince1970: ends / 1000),
                  state: state, usedAt: (object["used_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) })
    }

    public func state(at now: Date) -> OfferWindowState {
        OfferWindowRules.state(self, now: now) ?? .open
    }

    public func reread(at now: Date) -> OfferWindow {
        var copy = self
        copy.state = state(at: now)
        return copy
    }
}

public struct OfferWindowPurchase: Sendable, Hashable {
    public var store: StoreName
    public var productID: String
    public var basePlan: String?

    public init(store: StoreName, productID: String, basePlan: String? = nil) {
        self.store = store
        self.productID = productID
        self.basePlan = basePlan
    }

    public init(_ transaction: StoreTransaction) {
        self.init(store: transaction.store, productID: transaction.productID, basePlan: transaction.basePlan)
    }
}

public enum OfferWindowRules {
    public static let maxClockAhead: TimeInterval = 10 * 60

    public static func state(_ window: OfferWindow?, now: Date) -> OfferWindowState? {
        guard let window else { return nil }
        if window.state == .used { return .used }
        return now >= window.endsAt ? .expired : .open
    }

    public static func start(existing: OfferWindow?, offerID: String, startedAt: Date, serverNow: Date, windowMinutes: Int) -> OfferWindow {
        if let existing { return existing.reread(at: serverNow) }
        let start = startedAt.timeIntervalSince(serverNow) >= maxClockAhead ? serverNow : startedAt
        return OfferWindow(offerID: offerID, startedAt: start, endsAt: start.addingTimeInterval(TimeInterval(windowMinutes * 60))).reread(at: serverNow)
    }

    public static func merge(local: OfferWindow?, server: OfferWindow?, now: Date) -> OfferWindow? {
        switch (local, server) {
        case (nil, nil): return nil
        case (nil, let server?): return server.reread(at: now)
        case (let local?, nil): return local.reread(at: now)
        case (let local?, let server?):
            var merged = server.startedAt <= local.startedAt ? server : local
            let used = local.state == .used || server.state == .used
            merged.state = used ? .used : .open
            merged.usedAt = used ? [local.usedAt, server.usedAt].compactMap { $0 }.min() : nil
            return merged.reread(at: now)
        }
    }

    public static func matches(_ purchase: OfferWindowPurchase, packages: [PurchaseCatalogPackage]) -> Bool {
        packages.contains { package in
            switch purchase.store {
            case .appStore: package.ios == purchase.productID
            case .playStore: package.android?.product == purchase.productID && package.android?.basePlan == purchase.basePlan
            }
        }
    }

    public static func use(_ window: OfferWindow?, packages: [PurchaseCatalogPackage], purchase: OfferWindowPurchase, now: Date) -> OfferWindow? {
        guard var window else { return nil }
        guard state(window, now: now) == .open, matches(purchase, packages: packages) else { return window.reread(at: now) }
        window.state = .used
        window.usedAt = now
        return window
    }
}
