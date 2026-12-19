import AnalyticsCore

public enum JournalEvent: AnalyticsEvent {

    case screenViewed(screen: ScreenName)

    case tapped(target: TapTarget, screen: ScreenName)

    case onboardingStep(step: OnboardingStep, index: Int, flow: OnboardingFlow? = nil)

    case onboardingCompleted(flow: OnboardingFlow? = nil, steps: Int)

    case signedIn(provider: SignInProvider, source: SignInSource)

    case experimentAssigned(experiment: Experiment, arm: Arm)

    case paywallShown(source: PaywallSource, pwId: PwId, nth: Int, placement: CampaignPlacementName? = nil, gate: PaywallGate? = nil, closeButton: PaywallCloseButton? = nil, flowStep: ScreenFlowStepId? = nil, variant: Variant)

    case paywallLoaded(source: PaywallSource, pwId: PwId, result: PaywallLoadResult, loadS: Double)

    case paywallScrolled(source: PaywallSource, pwId: PwId, section: PaywallSection)

    case paywallPlanSelected(source: PaywallSource, pwId: PwId, to: PlanPeriod)

    case paywallPurchaseTapped(source: PaywallSource, pwId: PwId, product: PlanPeriod, openS: Int, placement: CampaignPlacementName? = nil, gate: PaywallGate? = nil, closeButton: PaywallCloseButton? = nil, flowStep: ScreenFlowStepId? = nil)

    case paywallPurchaseResult(source: PaywallSource, pwId: PwId, product: PlanPeriod, result: PurchaseResult, sheetS: Int, placement: CampaignPlacementName? = nil, gate: PaywallGate? = nil, closeButton: PaywallCloseButton? = nil, flowStep: ScreenFlowStepId? = nil)

    case paywallBackgrounded(source: PaywallSource, pwId: PwId, openS: Int)

    case paywallClosed(source: PaywallSource, pwId: PwId, result: PaywallCloseResult, via: PaywallCloseVia, product: PlanPeriod? = nil, openS: Int, placement: CampaignPlacementName? = nil, gate: PaywallGate? = nil, closeButton: PaywallCloseButton? = nil, flowStep: ScreenFlowStepId? = nil)

    case purchaseCompleted(source: PaywallSource, pwId: PwId, product: PlanPeriod)

    case restoreCompleted(source: RestoreSource, result: RestoreResult)

    case reviewRequested(moment: ReviewMomentName)

    case entrySaved(screen: ScreenName, words: Int, streak: Int? = nil)

    public enum ScreenName: String, Sendable, CaseIterable {
        case onboarding
        case paywall
        case settings
        case notices
        case home
        case entry
    }

    public enum TapTarget: String, Sendable, CaseIterable {
        case close
        case `continue`
        case purchase
        case restore
        case review
        case share
    }

    public enum OnboardingStep: String, Sendable, CaseIterable {
        case paywall
    }

    public enum SignInProvider: String, Sendable, CaseIterable {
        case apple
        case google
        case anonymous
        case email
        case other
    }

    public enum SignInSource: String, Sendable, CaseIterable {
        case onboarding
        case settings
        case gate
    }

    public enum PaywallSource: String, Sendable, CaseIterable {
        case onboarding
        case settings
        case limit
        case entryLimit = "entry_limit"
    }

    public enum PaywallGate: String, Sendable, CaseIterable {
        case purchase
        case none
    }

    public enum PaywallCloseButton: String, Sendable, CaseIterable {
        case always
        case never
        case ifFollowUp = "if_follow_up"
    }

    public enum Variant: String, Sendable, CaseIterable {
        case cards
        case plain
    }

    public enum PaywallLoadResult: String, Sendable, CaseIterable {
        case ok
        case unavailable
    }

    public enum PaywallSection: String, Sendable, CaseIterable {
        case benefits
        case plans
        case comparison
    }

    public enum PlanPeriod: String, Sendable, CaseIterable {
        case yearly
        case monthly
        case weekly
        case lifetime
    }

    public enum PurchaseResult: String, Sendable, CaseIterable {
        case purchased
        case cancelled
        case pending
        case failed
    }

    public enum PaywallCloseResult: String, Sendable, CaseIterable {
        case purchased
        case restored
        case dismissed
    }

    public enum PaywallCloseVia: String, Sendable, CaseIterable {
        case closeButton = "close_button"
        case later
        case continueFree = "continue_free"
        case auto
        case swipeDown = "swipe_down"
    }

    public enum RestoreSource: String, Sendable, CaseIterable {
        case paywall
        case settings
    }

    public enum RestoreResult: String, Sendable, CaseIterable {
        case restored
        case nothingToRestore = "nothing_to_restore"
        case failed
    }

    public enum ReviewMomentName: String, Sendable, CaseIterable {
        case afterNotice = "after_notice"
    }

    public struct OnboardingFlow: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[A-Za-z0-9_.-]{1,64}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public struct Experiment: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[a-z0-9_]{1,40}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public struct Arm: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[a-z0-9_]{1,40}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public struct PwId: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[a-f0-9]{8}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public struct CampaignPlacementName: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[a-z0-9_]{1,40}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public struct ScreenFlowStepId: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[a-z][a-z0-9_]{0,31}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public var name: String {
        switch self {
        case .screenViewed(_): return "screen_viewed"
        case .tapped(_, _): return "tapped"
        case .onboardingStep(_, _, _): return "onboarding_step"
        case .onboardingCompleted(_, _): return "onboarding_completed"
        case .signedIn(_, _): return "signed_in"
        case .experimentAssigned(_, _): return "experiment_assigned"
        case .paywallShown(_, _, _, _, _, _, _, _): return "paywall_shown"
        case .paywallLoaded(_, _, _, _): return "paywall_loaded"
        case .paywallScrolled(_, _, _): return "paywall_scrolled"
        case .paywallPlanSelected(_, _, _): return "paywall_plan_selected"
        case .paywallPurchaseTapped(_, _, _, _, _, _, _, _): return "paywall_purchase_tapped"
        case .paywallPurchaseResult(_, _, _, _, _, _, _, _, _): return "paywall_purchase_result"
        case .paywallBackgrounded(_, _, _): return "paywall_backgrounded"
        case .paywallClosed(_, _, _, _, _, _, _, _, _, _): return "paywall_closed"
        case .purchaseCompleted(_, _, _): return "purchase_completed"
        case .restoreCompleted(_, _): return "restore_completed"
        case .reviewRequested(_): return "review_requested"
        case .entrySaved(_, _, _): return "entry_saved"
        }
    }

    public var kind: EventKind {
        switch self {
        case .screenViewed(_): return .screen
        case .tapped(_, _): return .interaction
        case .onboardingStep(_, _, _): return .screen
        case .onboardingCompleted(_, _): return .outcome
        case .signedIn(_, _): return .outcome
        case .experimentAssigned(_, _): return .outcome
        case .paywallShown(_, _, _, _, _, _, _, _): return .impression
        case .paywallLoaded(_, _, _, _): return .outcome
        case .paywallScrolled(_, _, _): return .impression
        case .paywallPlanSelected(_, _, _): return .interaction
        case .paywallPurchaseTapped(_, _, _, _, _, _, _, _): return .interaction
        case .paywallPurchaseResult(_, _, _, _, _, _, _, _, _): return .outcome
        case .paywallBackgrounded(_, _, _): return .outcome
        case .paywallClosed(_, _, _, _, _, _, _, _, _, _): return .outcome
        case .purchaseCompleted(_, _, _): return .outcome
        case .restoreCompleted(_, _): return .outcome
        case .reviewRequested(_): return .outcome
        case .entrySaved(_, _, _): return .outcome
        }
    }

    public var dedup: DedupScope {
        switch self {
        case .screenViewed(_): return .always
        case .tapped(_, _): return .always
        case .onboardingStep(_, _, _): return .always
        case .onboardingCompleted(_, _): return .install
        case .signedIn(_, _): return .always
        case .experimentAssigned(_, _): return .install
        case .paywallShown(_, _, _, _, _, _, _, _): return .always
        case .paywallLoaded(_, _, _, _): return .always
        case .paywallScrolled(_, _, _): return .always
        case .paywallPlanSelected(_, _, _): return .always
        case .paywallPurchaseTapped(_, _, _, _, _, _, _, _): return .always
        case .paywallPurchaseResult(_, _, _, _, _, _, _, _, _): return .always
        case .paywallBackgrounded(_, _, _): return .always
        case .paywallClosed(_, _, _, _, _, _, _, _, _, _): return .always
        case .purchaseCompleted(_, _, _): return .always
        case .restoreCompleted(_, _): return .always
        case .reviewRequested(_): return .always
        case .entrySaved(_, _, _): return .always
        }
    }

    public var parameters: [String: AnalyticsValue] {
        switch self {
        case let .screenViewed(screen): return ["screen": .text(screen.rawValue)]
        case let .tapped(target, screen): return ["target": .text(target.rawValue), "screen": .text(screen.rawValue)]
        case let .onboardingStep(step, index, flow):
            var parameters: [String: AnalyticsValue] = ["step": .text(step.rawValue), "index": .count(index)]
            if let flow { parameters["flow"] = .text(flow.rawValue) }
            return parameters
        case let .onboardingCompleted(flow, steps):
            var parameters: [String: AnalyticsValue] = ["steps": .count(steps)]
            if let flow { parameters["flow"] = .text(flow.rawValue) }
            return parameters
        case let .signedIn(provider, source): return ["provider": .text(provider.rawValue), "source": .text(source.rawValue)]
        case let .experimentAssigned(experiment, arm): return ["experiment": .text(experiment.rawValue), "arm": .text(arm.rawValue)]
        case let .paywallShown(source, pwId, nth, placement, gate, closeButton, flowStep, variant):
            var parameters: [String: AnalyticsValue] = ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "nth": .bucket(nth, edges: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]), "variant": .text(variant.rawValue)]
            if let placement { parameters["placement"] = .text(placement.rawValue) }
            if let gate { parameters["gate"] = .text(gate.rawValue) }
            if let closeButton { parameters["close_button"] = .text(closeButton.rawValue) }
            if let flowStep { parameters["flow_step"] = .text(flowStep.rawValue) }
            return parameters
        case let .paywallLoaded(source, pwId, result, loadS): return ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "result": .text(result.rawValue), "load_s": .number(loadS)]
        case let .paywallScrolled(source, pwId, section): return ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "section": .text(section.rawValue)]
        case let .paywallPlanSelected(source, pwId, to): return ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "to": .text(to.rawValue)]
        case let .paywallPurchaseTapped(source, pwId, product, openS, placement, gate, closeButton, flowStep):
            var parameters: [String: AnalyticsValue] = ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "product": .text(product.rawValue), "open_s": .count(openS)]
            if let placement { parameters["placement"] = .text(placement.rawValue) }
            if let gate { parameters["gate"] = .text(gate.rawValue) }
            if let closeButton { parameters["close_button"] = .text(closeButton.rawValue) }
            if let flowStep { parameters["flow_step"] = .text(flowStep.rawValue) }
            return parameters
        case let .paywallPurchaseResult(source, pwId, product, result, sheetS, placement, gate, closeButton, flowStep):
            var parameters: [String: AnalyticsValue] = ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "product": .text(product.rawValue), "result": .text(result.rawValue), "sheet_s": .count(sheetS)]
            if let placement { parameters["placement"] = .text(placement.rawValue) }
            if let gate { parameters["gate"] = .text(gate.rawValue) }
            if let closeButton { parameters["close_button"] = .text(closeButton.rawValue) }
            if let flowStep { parameters["flow_step"] = .text(flowStep.rawValue) }
            return parameters
        case let .paywallBackgrounded(source, pwId, openS): return ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "open_s": .count(openS)]
        case let .paywallClosed(source, pwId, result, via, product, openS, placement, gate, closeButton, flowStep):
            var parameters: [String: AnalyticsValue] = ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "result": .text(result.rawValue), "via": .text(via.rawValue), "open_s": .count(openS)]
            if let product { parameters["product"] = .text(product.rawValue) }
            if let placement { parameters["placement"] = .text(placement.rawValue) }
            if let gate { parameters["gate"] = .text(gate.rawValue) }
            if let closeButton { parameters["close_button"] = .text(closeButton.rawValue) }
            if let flowStep { parameters["flow_step"] = .text(flowStep.rawValue) }
            return parameters
        case let .purchaseCompleted(source, pwId, product): return ["source": .text(source.rawValue), "pw_id": .text(pwId.rawValue), "product": .text(product.rawValue)]
        case let .restoreCompleted(source, result): return ["source": .text(source.rawValue), "result": .text(result.rawValue)]
        case let .reviewRequested(moment): return ["moment": .text(moment.rawValue)]
        case let .entrySaved(screen, words, streak):
            var parameters: [String: AnalyticsValue] = ["screen": .text(screen.rawValue), "words": .bucket(words, edges: [1, 50, 200])]
            if let streak { parameters["streak"] = .bucket(streak, edges: [1, 2, 10], labels: ["0", "1", "2_9", "10+"]) }
            return parameters
        }
    }
}

public enum JournalUserProperty: AnalyticsUserProperty {

    public var name: String {
        switch self {
        }
    }

    public var value: String {
        switch self {
        }
    }
}

public extension AnalyticsClient {

    func track(_ event: JournalEvent) {
        track(event as any AnalyticsEvent)
    }
}
