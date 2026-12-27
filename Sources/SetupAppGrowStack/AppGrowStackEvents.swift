import AnalyticsCore
import AppGrowStackCore
import AppLinks
import CampaignCore
import Foundation
import RulesCore
import SessionsCore

public struct CampaignAnalyticsEvent: AnalyticsEvent {
    public let name: String
    public let parameters: [String: AnalyticsValue]

    public init(_ event: CampaignEvent) {
        name = event.name
        parameters = event.parameters.mapValues(AnalyticsValue.init)
    }

    public var kind: EventKind { AppGrowStackEventKinds.kind(of: name) }
    public var dedup: DedupScope { .always }
}

public struct RemoteScreenAnalyticsEvent: AnalyticsEvent {
    private static let occurrenceEdges = Array(1...11)

    public let name: String
    public let parameters: [String: AnalyticsValue]

    public init(_ event: RemoteScreenEvent) {
        name = event.name
        var parameters: [String: AnalyticsValue] = [:]
        for (key, value) in event.props {
            if let mapped = AnalyticsValue(value) { parameters[key] = mapped }
        }
        if case .count(let nth)? = parameters["nth"] {
            parameters["nth"] = .bucket(nth, edges: Self.occurrenceEdges)
        }
        self.parameters = parameters
    }

    public var kind: EventKind { AppGrowStackEventKinds.kind(of: name) }
    public var dedup: DedupScope { .always }
}

public struct LinkAnalyticsEvent: AnalyticsEvent {
    public let name: String
    public let parameters: [String: AnalyticsValue]

    public init(_ event: LinkEvent) {
        name = event.name
        parameters = event.parameters.mapValues {
            switch $0 {
            case .string(let text): .text(text)
            case .bool(let flag): .flag(flag)
            }
        }
    }

    public var kind: EventKind { AppGrowStackEventKinds.kind(of: name) }
    public var dedup: DedupScope { .always }
}

extension AppLinks {
    public var campaignFacts: [String: CampaignValue] {
        facts.mapValues {
            switch $0 {
            case .string(let text): .string(text)
            case .int(let count): .int(count)
            }
        }
    }
}

public enum AppGrowStackEventKinds {
    static let impressions: Set<String> = [
        "campaign_shown", "screen_shown", "paywall_shown", "paywall_step_shown", "paywall_scrolled", "experiment_exposed", "notice_shown",
    ]
    static let interactions: Set<String> = [
        "campaign_tapped", "campaign_dismissed", "screen_action", "paywall_purchase_tapped", "paywall_plan_selected", "notice_opened",
        "notice_link_tapped", "debug_menu_opened", "debug_override_changed", "debug_reset", "debug_scenario_applied", CampaignEngine.sessionStarted,
    ]

    public static func kind(of name: String) -> EventKind {
        if impressions.contains(name) { return .impression }
        if interactions.contains(name) { return .interaction }
        return .outcome
    }

    public static func isMadeBySDK(_ name: String) -> Bool {
        name.hasPrefix("campaign") || name.hasPrefix("survey_") || name.hasPrefix("screen_") || name.hasPrefix("sdk_")
            || name == "app_updated" || name == "link_opened"
    }

    public static func isMadeBySDK(_ event: any AnalyticsEvent) -> Bool {
        guard event.name == "link_opened" else { return isMadeBySDK(event.name) }
        guard case .text(let kind)? = event.parameters["kind"] else { return true }
        return kind != "app" && kind != "deferred"
    }
}

public final class AppGrowStackEventTap: AnalyticsClient, @unchecked Sendable {
    private let lock = NSLock()
    private var observer: (any CampaignEventObserving)?
    private var activity: AppGrowStackActivity?
    private var sessions: AppSessions?

    public init() {}

    public func connect(_ observer: any CampaignEventObserving, activity: AppGrowStackActivity?) {
        lock.withLock {
            self.observer = observer
            self.activity = activity
        }
    }

    public func connect(sessions: AppSessions) {
        lock.withLock { self.sessions = sessions }
    }

    public var sessionEventProps: [String: String] {
        AppGrowStack.sessionEventProps(lock.withLock { sessions })
    }

    public func track(_ event: any AnalyticsEvent) {
        let props = event.parameters.mapValues(CampaignValue.init)
        if let sessions = lock.withLock({ self.sessions }) {
            let name = event.name
            let sessionProps = props.mapValues { Optional(SessionValue($0)) }
            Task { @MainActor in sessions.observe(name, sessionProps) }
        }
        let (observer, activity) = lock.withLock { (self.observer, self.activity) }
        if event.name == CampaignEngine.screenViewed {
            observer?.observe(event.name, props)
            return
        }
        guard !AppGrowStackEventKinds.isMadeBySDK(event) else { return }
        observer?.observe(event.name, props)
        activity?.record(AppGrowStackActivity.Event(name: event.name, at: Date(), props: props.mapValues(AppGrowStackActivity.Value.init)))
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {}
}

extension AppGrowStackActivity {
    public func recordShown(_ event: CampaignEvent, at now: Date = Date()) {
        guard event.name == "campaign_shown", case .string(let campaign)? = event.parameters["campaign"],
              case .int(let version)? = event.parameters["set_version"] else { return }
        record(ShownCampaign(campaign: campaign, setVersion: version, at: now))
    }
}

extension AnalyticsValue {
    init(_ value: CampaignValue) {
        switch value {
        case .string(let text): self = .text(text)
        case .int(let count): self = .count(count)
        case .double(let number): self = .number(number)
        case .bool(let flag): self = .flag(flag)
        }
    }

    init?(_ json: JSONValue) {
        switch json {
        case .null, .array, .object: return nil
        case .bool(let flag): self = .flag(flag)
        case .int(let count): self = .count(count)
        case .double(let number): self = .number(number)
        case .string(let text): self = .text(text)
        }
    }
}

extension CampaignValue {
    init(_ value: AnalyticsValue) {
        switch value {
        case .text(let text): self = .string(text)
        case .count(let count): self = .int(count)
        case .number(let number): self = .double(number)
        case .flag(let flag): self = .bool(flag)
        }
    }
}

extension SessionValue {
    init(_ value: CampaignValue) {
        switch value {
        case .string(let text): self = .string(text)
        case .int(let count): self = .int(count)
        case .double(let number): self = .double(number)
        case .bool(let flag): self = .bool(flag)
        }
    }
}

extension AppGrowStackActivity.Value {
    init(_ value: CampaignValue) {
        switch value {
        case .string(let text): self = .string(text)
        case .int(let count): self = .int(count)
        case .double(let number): self = .double(number)
        case .bool(let flag): self = .bool(flag)
        }
    }
}
