import Foundation

public struct SessionMarkRules: Sendable {
    public struct Rule: Sendable {
        public var kind: SessionMarkKind
        public var refProp: String?
        public var fixedRef: String?
        public var sideProp: String?

        public init(kind: SessionMarkKind, refProp: String? = nil, fixedRef: String? = nil, sideProp: String? = nil) {
            self.kind = kind
            self.refProp = refProp
            self.fixedRef = fixedRef
            self.sideProp = sideProp
        }
    }

    public var rules: [String: Rule]

    public init(rules: [String: Rule]) { self.rules = rules }

    public static let standard = SessionMarkRules(rules: [
        "campaign_shown": Rule(kind: .campaignShown, refProp: "campaign", sideProp: "side"),
        "campaign_eligible": Rule(kind: .campaignEligible, refProp: "campaign", sideProp: "side"),
        "paywall_shown": Rule(kind: .paywallShown, refProp: "source"),
        "purchase_completed": Rule(kind: .purchaseCompleted, refProp: "product"),
        "onboarding_step": Rule(kind: .onboardingStep, refProp: "step"),
        "onboarding_completed": Rule(kind: .onboardingStep, fixedRef: "completed"),
        "notify_opened": Rule(kind: .notifyOpened, refProp: "notification")
    ])

    public func mark(for name: String, props: [String: SessionValue?], at t: Int) -> SessionEvent? {
        guard let rule = rules[name] else { return nil }
        let fromProp = rule.refProp.flatMap { props[$0] ?? nil }.map(Self.text)
        let ref = String((fromProp ?? rule.fixedRef ?? name).prefix(80))
        let side = rule.sideProp.flatMap { props[$0] ?? nil }?.string.flatMap { ["treatment", "holdout"].contains($0) ? $0 : nil }
        return .mark(t: t, kind: rule.kind, ref: ref.isEmpty ? name : ref, side: side)
    }

    static func text(_ value: SessionValue) -> String {
        switch value {
        case .string(let text): text
        case .int(let number): String(number)
        case .double(let number): String(number)
        case .bool(let flag): String(flag)
        }
    }
}
