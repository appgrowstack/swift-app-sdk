import Foundation

public struct CampaignContext: Sendable, Equatable {
    public var platform: String
    public var appVersion: String
    public var build: String
    public var channel: String
    public var lang: String
    public var region: String
    public var timeZone: TimeZone
    public var firstSeenAt: Date?

    public init(platform: String = "ios", appVersion: String, build: String, channel: String,
                lang: String, region: String, timeZone: TimeZone = .current, firstSeenAt: Date? = nil) {
        self.platform = platform
        self.appVersion = appVersion
        self.build = build
        self.channel = channel
        self.lang = lang
        self.region = region
        self.timeZone = timeZone
        self.firstSeenAt = firstSeenAt
    }
}

public struct CampaignObservedEvent: Sendable, Equatable {
    public let name: String
    public let props: [String: CampaignValue]

    public init(name: String, props: [String: CampaignValue] = [:]) {
        self.name = name
        self.props = props
    }
}

public enum CampaignSide: String, Sendable, Hashable, Codable {
    case treatment
    case holdout
}

public struct CampaignRecord: Sendable, Equatable, Codable {
    public var shownCount: Int
    public var lastShownAt: Date?
    public var shownByAppVersion: [String: Int]
    public var dismissedAt: Date?
    public var actionCompletedAt: Date?

    public init(shownCount: Int = 0, lastShownAt: Date? = nil, shownByAppVersion: [String: Int] = [:],
                dismissedAt: Date? = nil, actionCompletedAt: Date? = nil) {
        self.shownCount = shownCount
        self.lastShownAt = lastShownAt
        self.shownByAppVersion = shownByAppVersion
        self.dismissedAt = dismissedAt
        self.actionCompletedAt = actionCompletedAt
    }

    enum CodingKeys: String, CodingKey { case shownCount, lastShownAt, shownByAppVersion, dismissedAt, actionCompletedAt }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shownCount = try container.decodeIfPresent(Int.self, forKey: .shownCount) ?? 0
        lastShownAt = try container.decodeIfPresent(Date.self, forKey: .lastShownAt)
        shownByAppVersion = try container.decodeIfPresent([String: Int].self, forKey: .shownByAppVersion) ?? [:]
        dismissedAt = try container.decodeIfPresent(Date.self, forKey: .dismissedAt)
        actionCompletedAt = try container.decodeIfPresent(Date.self, forKey: .actionCompletedAt)
    }

    mutating func count(at date: Date, appVersion: String) {
        shownCount += 1
        lastShownAt = date
        shownByAppVersion[appVersion, default: 0] += 1
    }
}

public struct CampaignHistory: Sendable, Equatable, Codable {
    public var shownAt: [Date]
    public var campaigns: [String: CampaignRecord]
    public var lastPopupAt: Date?
    public var counts: CampaignCounts?

    public init(shownAt: [Date] = [], campaigns: [String: CampaignRecord] = [:], lastPopupAt: Date? = nil,
                counts: CampaignCounts? = nil) {
        self.shownAt = shownAt
        self.campaigns = campaigns
        self.lastPopupAt = lastPopupAt
        self.counts = counts
    }
}

public struct CampaignEvent: Sendable, Equatable {
    public let name: String
    public let parameters: [String: CampaignValue]

    public init(name: String, parameters: [String: CampaignValue]) {
        self.name = name
        self.parameters = parameters
    }

    public var stringParameters: [String: String] { parameters.mapValues(\.description) }

    static func rejected(_ campaign: String, version: Int, reason: CampaignRejectReason) -> Self {
        .init(name: "campaign_rejected", parameters: ["campaign": .string(campaign), "set_version": .int(version), "reason": .string(reason.rawValue)])
    }

    static func skipped(_ campaign: String, version: Int, trigger: String, reason: CampaignSkipReason) -> Self {
        .init(name: "campaign_skipped", parameters: ["campaign": .string(campaign), "set_version": .int(version), "trigger": .string(trigger), "reason": .string(reason.rawValue)])
    }

    static func eligible(_ campaign: String, version: Int, trigger: String, side: CampaignSide, propensity: Double,
                         policyVersion: Int) -> Self {
        let parameters: [String: CampaignValue] = [
            "campaign": .string(campaign), "set_version": .int(version), "trigger": .string(trigger), "side": .string(side.rawValue),
            "propensity": propensity == propensity.rounded() ? .int(Int(propensity)) : .double(propensity),
            "policy_version": .int(policyVersion),
        ]
        return .init(name: "campaign_eligible", parameters: parameters)
    }

    static func stale(version: Int, hours: Int) -> Self {
        .init(name: "campaigns_stale", parameters: ["set_version": .int(version), "hours": .int(hours)])
    }

    static func loaded(version: Int, result: CampaignsLoadResult, ageSeconds: Int) -> Self {
        .init(name: "campaigns_loaded", parameters: [
            "set_version": .int(version), "result": .string(result.rawValue), "age_seconds": .int(ageSeconds),
        ])
    }

    static func presented(_ choice: CampaignScreenChoice, _ presented: CampaignScreenPresented) -> Self {
        var parameters: [String: CampaignValue] = [
            "campaign": .string(choice.campaign), "set_version": .int(choice.setVersion), "trigger": .string(choice.trigger),
            "placement": .string(choice.placement), "screen": .string(presented.screen), "render": .string(presented.render.rawValue),
            "miss": .string(presented.miss.rawValue), "register_ms": .int(presented.registerMs), "decide_ms": .int(presented.decideMs),
        ]
        let optional: [(String, Int?)] = [
            ("facts_ms", presented.factsMs), ("ready_ms", presented.readyMs), ("present_ms", presented.presentMs),
            ("presented_ms", presented.presentedMs),
        ]
        for case let (key, value?) in optional { parameters[key] = .int(value) }
        if let reason = presented.fallbackReason { parameters["fallback_reason"] = .string(reason.rawValue) }
        return .init(name: "campaign_presented", parameters: parameters)
    }

    static func appUpdated(from: String, to: String) -> Self {
        .init(name: "app_updated", parameters: ["from_version": .string(from), "to_version": .string(to)])
    }
}

public struct CampaignScreenPresented: Sendable, Hashable {
    public enum Render: String, Sendable, Hashable, CaseIterable {
        case prepared
        case opened
        case fallback
    }

    public enum Miss: String, Sendable, Hashable, CaseIterable {
        case none
        case keyMismatch = "key_mismatch"
        case evicted
        case staleSet = "stale_set"
        case failed
        case notPrepared = "not_prepared"
    }

    public enum FallbackReason: String, Sendable, Hashable, CaseIterable {
        case notReady = "not_ready"
        case failed
        case noPresenter = "no_presenter"
    }

    public var screen: String
    public var render: Render
    public var miss: Miss
    public var fallbackReason: FallbackReason?
    public var factsMs: Int?
    public var registerMs: Int
    public var decideMs: Int
    public var readyMs: Int?
    public var presentMs: Int?
    public var presentedMs: Int?

    public init(screen: String, render: Render, miss: Miss, fallbackReason: FallbackReason? = nil, factsMs: Int? = nil, registerMs: Int,
                decideMs: Int, readyMs: Int? = nil, presentMs: Int? = nil, presentedMs: Int? = nil) {
        self.screen = screen
        self.render = render
        self.miss = miss
        self.fallbackReason = render == .fallback ? fallbackReason : nil
        self.factsMs = factsMs
        self.registerMs = registerMs
        self.decideMs = decideMs
        self.readyMs = readyMs
        self.presentMs = presentMs
        self.presentedMs = presentedMs
    }
}

enum CampaignsLoadResult: String, Sendable, Equatable {
    case fetched
    case notModified = "not_modified"
    case cached
    case none
}

public enum CampaignSkipReason: String, Sendable, Error, CaseIterable {
    case busy
    case lowerPriority = "lower_priority"
    case missingLocale = "missing_locale"
    case imageNotReady = "image_not_ready"
    case factUnavailable = "fact_unavailable"
    case withdrawn
    case countNotReady = "count_not_ready"
    case movedOn = "moved_on"
    case screenMissing = "screen_missing"
    case limitedMaxPerSession = "limited_max_per_session"
    case limitedMaxPerDay = "limited_max_per_day"
    case limitedMinMinutesBetween = "limited_min_minutes_between"

    init?(productLimit limit: CampaignOutcome.Limit) {
        switch limit {
        case .maxPerSession: self = .limitedMaxPerSession
        case .maxPerDay: self = .limitedMaxPerDay
        case .minMinutesBetween: self = .limitedMinMinutesBetween
        case .maxShown, .maxPerAppVersion, .minHoursBetween, .afterDismiss, .afterAction, .notAfterInLaunch: return nil
        }
    }

    var isProductLimit: Bool {
        switch self {
        case .limitedMaxPerSession, .limitedMaxPerDay, .limitedMinMinutesBetween: true
        default: false
        }
    }
}

public enum CampaignDismissal: String, Sendable {
    case secondary
    case closeButton = "close_button"
    case swipeDown = "swipe_down"
    case outside

    public init?(closedBy how: RemoteScreenCloseHow) {
        switch how {
        case .closeButton: self = .closeButton
        case .swipe: self = .swipeDown
        case .action: self = .secondary
        case .purchased: return nil
        }
    }
}
