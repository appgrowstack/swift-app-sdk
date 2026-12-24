import Foundation
import RulesCore

public struct RemoteScreenEvent: Sendable, Hashable {
    public let name: String
    public let props: [String: JSONValue]

    public init(name: String, props: [String: JSONValue]) {
        self.name = name
        self.props = props
    }

    public static func closed(screen: String, seconds: Int, how: RemoteScreenCloseHow) -> Self {
        .init(name: "screen_closed", props: ["screen": .string(screen), "seconds": .int(seconds), "how": .string(how.rawValue)])
    }

    public static func failed(screen: String, reason: RemoteScreenFailure) -> Self {
        .init(name: "screen_failed", props: ["screen": .string(screen), "reason": .string(reason.rawValue)])
    }
}

public struct RemoteScreenPaywallRecorder: Sendable {
    public private(set) var plan: RemoteScreenPlan
    public let paywallID: String
    private var shownAt: Date?
    private var purchaseTappedAt: Date?
    private var lastProduct: String?
    private var lastPurchase: RemoteScreenPurchaseResult?
    private var planSelected = false

    public init(plan: RemoteScreenPlan, paywallID: String = String(format: "%08x", UInt32.random(in: .min ... .max))) {
        self.plan = plan
        self.paywallID = paywallID
    }

    mutating func retarget(_ plan: RemoteScreenPlan) {
        self.plan = plan
    }

    private var isPaywall: Bool { plan.kind == .paywall }

    private func event(_ name: String, _ extra: [String: JSONValue]) -> [RemoteScreenEvent] {
        guard isPaywall else { return [] }
        var props: [String: JSONValue] = ["source": .string(plan.source), "pw_id": .string(paywallID), "screen": .string(plan.screen),
                                          "placement": .string(plan.placement)]
        if let paywall = plan.paywall {
            props["gate"] = .string(paywall.gate.rawValue)
            props["close_button"] = .string(paywall.closeButtonSetting.rawValue)
            props["flow_step"] = paywall.flowStep.map(JSONValue.string)
        }
        return [RemoteScreenEvent(name: name, props: props.merging(extra) { _, new in new })]
    }

    private func seconds(since date: Date?, now: Date) -> Int { max(0, Int(now.timeIntervalSince(date ?? now))) }

    public mutating func shown(at now: Date, nth: () -> Int) -> [RemoteScreenEvent] {
        shownAt = now
        guard isPaywall else { return [] }
        return event("paywall_shown", ["nth": .int(nth())])
    }

    public mutating func purchaseTapped(_ product: RemoteScreenProduct, at now: Date) -> [RemoteScreenEvent] {
        purchaseTappedAt = now
        lastProduct = product.plan
        return event("paywall_purchase_tapped", ["product": .string(product.plan), "open_s": .int(seconds(since: shownAt, now: now))])
    }

    public mutating func selectedPlan() {
        planSelected = true
    }

    public mutating func purchaseResult(_ product: RemoteScreenProduct, _ result: RemoteScreenPurchaseResult, at now: Date) -> [RemoteScreenEvent] {
        lastPurchase = result
        return event("paywall_purchase_result", ["product": .string(product.plan), "result": .string(result.rawValue),
                                                 "sheet_s": .int(seconds(since: purchaseTappedAt, now: now))])
    }

    public func backgrounded(at now: Date) -> [RemoteScreenEvent] {
        guard shownAt != nil else { return [] }
        return event("paywall_backgrounded", ["open_s": .int(seconds(since: shownAt, now: now))])
    }

    public func closed(_ how: RemoteScreenCloseHow, restored: Bool = false, at now: Date) -> [RemoteScreenEvent] {
        guard shownAt != nil else { return [] }
        let open = seconds(since: shownAt, now: now)
        let result = how == .purchased ? (restored ? "restored" : "purchased") : "dismissed"
        var extra: [String: JSONValue] = ["result": .string(result), "via": .string(Self.via(how).rawValue), "open_s": .int(open)]
        if how == .purchased, let lastProduct { extra["product"] = .string(lastProduct) }
        return event("paywall_closed", extra)
    }

    public func close(_ how: RemoteScreenCloseHow, at now: Date) -> CampaignPaywallClose? {
        guard isPaywall, let shownAt else { return nil }
        let outcome: CampaignPaywallOutcome = switch (how, lastPurchase, lastProduct) {
        case (.purchased, _, _): .purchased
        case (_, .pending?, _): .pending
        case (_, .cancelled?, let plan?): .abandoned(plan: plan)
        case (_, .failed?, let plan?): .failed(plan: plan)
        default: .declined
        }
        return CampaignPaywallClose(placement: plan.placement, campaign: plan.campaign, screen: plan.screen, outcome: outcome,
                                    seconds: max(0, now.timeIntervalSince(shownAt)), planSelected: planSelected, via: Self.via(how))
    }

    static func via(_ how: RemoteScreenCloseHow) -> CampaignPaywallVia {
        switch how {
        case .closeButton: .closeButton
        case .swipe: .swipeDown
        case .action: .continueFree
        case .purchased: .auto
        }
    }
}
