import ExperimentCore
import Foundation
import RulesCore

public enum CampaignOutcome: Sendable, Equatable, CustomStringConvertible {
    case stale
    case rejected(CampaignRejectReason)
    case inactive(Inactive)
    case noTrigger
    case countNotReady
    case limited(Limit)
    case audience
    case factUnavailable
    case globalHoldout
    case heldOut
    case lowerPriority
    case missingLocale
    case imageNotReady
    case screenMissing
    case movedOn
    case busy
    case withdrawn
    case show

    public enum Inactive: String, Sendable, CaseIterable {
        case status, platform, appVersion = "app_version", channel
        case notStarted = "not_started", ended
    }

    public enum Limit: String, Sendable, CaseIterable {
        case maxShown = "max_shown", maxPerAppVersion = "max_per_app_version"
        case minHoursBetween = "min_hours_between"
        case afterDismiss = "after_dismiss", afterAction = "after_action"
        case notAfterInLaunch = "not_after_in_launch"
        case maxPerSession = "max_per_session", maxPerDay = "max_per_day"
        case minMinutesBetween = "min_minutes_between"
    }

    public var code: String {
        switch self {
        case .stale: "stale"
        case .rejected(let reason): "rejected:\(reason.rawValue)"
        case .inactive(let what): "inactive:\(what.rawValue)"
        case .noTrigger: "no_trigger"
        case .countNotReady: "count_not_ready"
        case .limited(let what): "limited:\(what.rawValue)"
        case .audience: "audience"
        case .factUnavailable: "fact_unavailable"
        case .globalHoldout: "global_holdout"
        case .heldOut: "held_out"
        case .lowerPriority: "lower_priority"
        case .missingLocale: "missing_locale"
        case .imageNotReady: "image_not_ready"
        case .screenMissing: "screen_missing"
        case .movedOn: "moved_on"
        case .busy: "busy"
        case .withdrawn: "withdrawn"
        case .show: "show"
        }
    }

    public var description: String { code }

    init(_ reason: CampaignSkipReason) {
        switch reason {
        case .busy: self = .busy
        case .lowerPriority: self = .lowerPriority
        case .missingLocale: self = .missingLocale
        case .imageNotReady: self = .imageNotReady
        case .factUnavailable: self = .factUnavailable
        case .withdrawn: self = .withdrawn
        case .countNotReady: self = .countNotReady
        case .limitedMaxPerSession: self = .limited(.maxPerSession)
        case .limitedMaxPerDay: self = .limited(.maxPerDay)
        case .limitedMinMinutesBetween: self = .limited(.minMinutesBetween)
        case .movedOn: self = .movedOn
        case .screenMissing: self = .screenMissing
        }
    }
}

public enum CampaignResolvedValue: Sendable, Hashable, Encodable {
    case text(String)
    case image(CampaignImage)
    case int(Int)
    case bool(Bool)
    case string(String)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value), .string(let value): try container.encode(value)
        case .image(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

public struct CampaignDecisionInput: Sendable {
    public var set: CampaignSet
    public var registry: CampaignRegistry
    public var fetchedAt: Date
    public var now: Date
    public var context: CampaignContext
    public var internalDevice: Bool
    public var person: String
    public var assignmentID: String?
    public var daysSinceFirstSeen: Int
    public var sessionSeconds: Int
    public var history: CampaignHistory
    public var sessionShown: Int
    public var launchEvents: [CampaignObservedEvent]
    public var event: CampaignObservedEvent
    public var texts: @Sendable (String) -> String?
    public var imagesReady: Set<URL>
    public var sides: [String: CampaignSide]
    public var segments: Set<String>
    public var params: CampaignParams
    public var preview: CampaignPreview
    public var deviceFacts: [String: CampaignValue]

    public init(set: CampaignSet, registry: CampaignRegistry, fetchedAt: Date, now: Date, context: CampaignContext,
                internalDevice: Bool = false, person: String, assignmentID: String? = nil, daysSinceFirstSeen: Int, sessionSeconds: Int = 0,
                history: CampaignHistory, sessionShown: Int, launchEvents: [CampaignObservedEvent] = [],
                event: CampaignObservedEvent,
                texts: @escaping @Sendable (String) -> String? = { _ in nil },
                imagesReady: Set<URL> = [], sides: [String: CampaignSide] = [:], segments: Set<String> = [],
                params: CampaignParams = .none, preview: CampaignPreview = .none, deviceFacts: [String: CampaignValue] = [:]) {
        self.set = set
        self.registry = registry
        self.fetchedAt = fetchedAt
        self.now = now
        self.context = context
        self.internalDevice = internalDevice
        self.person = person
        self.assignmentID = assignmentID
        self.daysSinceFirstSeen = daysSinceFirstSeen
        self.sessionSeconds = sessionSeconds
        self.history = history
        self.sessionShown = sessionShown
        self.launchEvents = launchEvents
        self.event = event
        self.texts = texts
        self.imagesReady = imagesReady
        self.sides = sides
        self.segments = segments
        self.params = params
        self.preview = preview
        self.deviceFacts = deviceFacts
    }
}

public struct CampaignDecision: Sendable {
    public struct Selection: Sendable {
        public let campaign: Campaign
        public let trigger: String
        public let waitSeconds: Int
        public let delaySeconds: Int
        public let values: [String: CampaignResolvedValue]
        public let params: [String]
        public let screen: CampaignScreen?
    }

    public struct Eligible: Sendable, Equatable {
        public let campaign: String
        public let trigger: String
        public let side: CampaignSide
    }

    public var shown: Selection?
    public var outcomes: [String: CampaignOutcome]
    public var records: [CampaignEvent]
    public var serverFactsRead: [String]
    public var eligible: [Eligible]
    public var notReadyReported: [String]
}

public struct CampaignRecheck: Sendable {
    public var outcome: CampaignOutcome
    public var shown: CampaignDecision.Selection?
    public var records: [CampaignEvent]
}

package enum CampaignRules {
    public static func decide(_ input: CampaignDecisionInput,
                              facts: @escaping @Sendable (String) async -> CampaignValue?) async -> CampaignDecision {
        var decision = CampaignDecision(shown: nil, outcomes: [:], records: [], serverFactsRead: [], eligible: [], notReadyReported: [])
        let set = input.set
        let version = set.version

        let age = input.now.timeIntervalSince(input.fetchedAt)
        if age > set.policy.cacheHours * 3600 {
            for campaign in set.campaigns where campaign.type != .screen { decision.outcomes[campaign.id] = .stale }
            decision.records.append(.stale(version: version, hours: Int(age / 3600)))
            return decision
        }

        let reader = FactReader(input: input, read: facts)
        let inGlobalHoldout = set.policy.globalHoldout
            && GlobalHoldout.side(project: set.project, person: input.person, internalDevice: input.internalDevice).side == .holdout
        var candidates: [(Campaign, CampaignTrigger)] = []
        let counts = CampaignCountReader(store: input.history.counts, event: input.event, now: input.now, timeZone: input.context.timeZone)
        var reported = Set(input.history.counts?.notReadyReported ?? [])
        func notReady(_ campaign: String, _ trigger: String) {
            guard reported.insert(campaign).inserted else { return }
            decision.notReadyReported.append(campaign)
            decision.records.append(.skipped(campaign, version: version, trigger: trigger, reason: .countNotReady))
        }

        for campaign in set.campaigns where campaign.type != .screen || !campaign.triggers.isEmpty {
            if let inactive = inactive(campaign, input) {
                decision.outcomes[campaign.id] = .inactive(inactive)
                continue
            }
            var props = Evaluator(props: input.event.props, reader: nil, segments: input.segments)
            var matched: CampaignTrigger?
            var unready: CampaignTrigger?
            for trigger in campaign.triggers where trigger.event == input.event.name {
                if let condition = trigger.condition {
                    guard await props.evaluate(condition, phase: .full) == Evaluator.Match.yes else { continue }
                }
                if trigger.event == appUpdated, !updatedAcross(campaign, input) { continue }
                if let count = trigger.count {
                    switch counts.trigger(trigger, count) {
                    case .notReady:
                        if unready == nil { unready = trigger }
                        continue
                    case .value(let got):
                        guard count.passes(got ?? 0) else { continue }
                    }
                }
                matched = trigger
                break
            }
            if props.mismatch { decision.records.append(.rejected(campaign.id, version: version, reason: .typeMismatch)) }
            guard let trigger = matched else {
                if let unready {
                    decision.outcomes[campaign.id] = .countNotReady
                    notReady(campaign.id, unready.id)
                } else {
                    decision.outcomes[campaign.id] = .noTrigger
                }
                continue
            }
            if let limit = limit(campaign, input) {
                decision.outcomes[campaign.id] = .limited(limit)
                if !inGlobalHoldout, let reason = await skipByProductLimit(campaign, limit, input, reader: reader, counts: counts) {
                    decision.records.append(.skipped(campaign.id, version: version, trigger: trigger.id, reason: reason))
                }
                continue
            }
            if let audience = campaign.audience {
                var evaluator = Evaluator(props: [:], reader: reader, segments: input.segments, counts: counts)
                var result = await evaluator.evaluate(audience, phase: .device)
                if result == Evaluator.Match.deferred { result = await evaluator.evaluate(audience, phase: .full) }
                if evaluator.mismatch { decision.records.append(.rejected(campaign.id, version: version, reason: .typeMismatch)) }
                if result != Evaluator.Match.yes {
                    if evaluator.serverUnavailable {
                        decision.outcomes[campaign.id] = .factUnavailable
                        decision.records.append(.skipped(campaign.id, version: version, trigger: trigger.id, reason: .factUnavailable))
                    } else if evaluator.countNotReady {
                        decision.outcomes[campaign.id] = .countNotReady
                        notReady(campaign.id, trigger.id)
                    } else {
                        decision.outcomes[campaign.id] = .audience
                    }
                    continue
                }
            }
            if inGlobalHoldout {
                decision.outcomes[campaign.id] = .globalHoldout
                continue
            }
            let side = side(of: campaign, input)
            decision.records.append(.eligible(campaign.id, version: version, trigger: trigger.id, side: side,
                                              propensity: propensity(of: campaign, side: side, input), policyVersion: version))
            decision.eligible.append(.init(campaign: campaign.id, trigger: trigger.id, side: side))
            if side == .holdout {
                decision.outcomes[campaign.id] = .heldOut
                continue
            }
            candidates.append((campaign, trigger))
        }
        decision.serverFactsRead = await reader.serverRead

        candidates.sort { ranksBefore($0.0, $1.0) }
        guard let (winner, trigger) = candidates.first else { return decision }
        for (loser, loserTrigger) in candidates.dropFirst() {
            decision.outcomes[loser.id] = .lowerPriority
            decision.records.append(.skipped(loser.id, version: version, trigger: loserTrigger.id, reason: .lowerPriority))
        }
        switch resolveContent(winner, input) {
        case .success(let content):
            decision.outcomes[winner.id] = .show
            decision.shown = .init(campaign: winner, trigger: trigger.id, waitSeconds: trigger.waitSeconds, delaySeconds: trigger.delaySeconds,
                                   values: content.values, params: content.params, screen: content.screen)
        case .failure(let reason):
            decision.outcomes[winner.id] = CampaignOutcome(reason)
            decision.records.append(.skipped(winner.id, version: version, trigger: trigger.id, reason: reason))
        }
        return decision
    }

    public static func recheck(_ selection: CampaignDecision.Selection, _ input: CampaignDecisionInput) -> CampaignRecheck {
        let id = selection.campaign.id
        let version = input.set.version
        guard let campaign = input.set.campaigns.first(where: { $0.id == id }) else {
            return .init(outcome: .withdrawn, shown: nil,
                         records: [.skipped(id, version: version, trigger: selection.trigger, reason: .withdrawn)])
        }
        if let inactive = inactive(campaign, input) { return .init(outcome: .inactive(inactive), shown: nil, records: []) }
        if let limit = limit(campaign, input) { return .init(outcome: .limited(limit), shown: nil, records: []) }
        switch resolveContent(campaign, input) {
        case .success(let content):
            let trigger = campaign.triggers.first { $0.id == selection.trigger }
            return .init(outcome: .show, shown: .init(campaign: campaign, trigger: selection.trigger,
                                                      waitSeconds: trigger?.waitSeconds ?? selection.waitSeconds,
                                                      delaySeconds: trigger?.delaySeconds ?? selection.delaySeconds,
                                                      values: content.values, params: content.params, screen: content.screen),
                         records: [])
        case .failure(let reason):
            return .init(outcome: CampaignOutcome(reason), shown: nil,
                         records: [.skipped(id, version: version, trigger: selection.trigger, reason: reason)])
        }
    }

    static func side(of campaign: Campaign, _ input: CampaignDecisionInput) -> CampaignSide {
        if input.internalDevice { return .treatment }
        if let side = input.sides[campaign.id] { return side }
        let side = ExperimentHoldout.side(project: input.set.project, assignmentID: input.assignmentID ?? input.person, layer: campaign.layer,
                                          holdout: campaign.holdout, internalDevice: false).side
        return side == .holdout ? .holdout : .treatment
    }

    static func propensity(of campaign: Campaign, side: CampaignSide, _ input: CampaignDecisionInput) -> Double {
        if input.internalDevice { return side == .treatment ? 1 : 0 }
        let share = ExperimentHoldout.share(campaign.holdout)
        return ExperimentHash.round6(side == .holdout ? share : 1 - share)
    }

    static func ranksBefore(_ lhs: Campaign, _ rhs: Campaign) -> Bool {
        if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
        let lhsStart = lhs.startsAt ?? .distantPast
        let rhsStart = rhs.startsAt ?? .distantPast
        if lhsStart != rhsStart { return lhsStart > rhsStart }
        return lhs.id < rhs.id
    }

    static let appUpdated = "app_updated"

    static func updatedAcross(_ campaign: Campaign, _ input: CampaignDecisionInput) -> Bool {
        guard let range = campaign.appVersion?[input.context.platform],
              case .string(let text)? = input.event.props["from_version"],
              let from = AppVersion(text) else { return false }
        return from < range.min
    }

    public static func versionAgeDays(_ set: CampaignSet, platform: String, appVersion: String, now: Date) -> Int? {
        guard let version = AppVersion(appVersion),
              let release = set.releases[platform]?.first(where: { $0.version == version }),
              !release.halted else { return nil }
        return max(0, Int((now.timeIntervalSince(release.releasedAt) / 86400).rounded(.down)))
    }

    static func inactive(_ campaign: Campaign, _ input: CampaignDecisionInput) -> CampaignOutcome.Inactive? {
        let context = input.context
        guard campaign.status == "active" else { return .status }
        guard campaign.platforms.contains(context.platform) else { return .platform }
        if let ranges = campaign.appVersion {
            guard let range = ranges[context.platform],
                  let version = AppVersion(context.appVersion), range.contains(version) else { return .appVersion }
        }
        guard campaign.channels.contains(context.channel) else { return .channel }
        if let start = campaign.startsAt, input.now < start { return .notStarted }
        if let end = campaign.endsAt, input.now >= end { return .ended }
        return nil
    }

    static func limit(_ campaign: Campaign, _ input: CampaignDecisionInput) -> CampaignOutcome.Limit? {
        let record = input.history.campaigns[campaign.id] ?? CampaignRecord()
        let limits = campaign.limits
        let now = input.now
        if record.shownCount >= limits.maxShown { return .maxShown }
        if let perVersion = limits.maxPerAppVersion,
           record.shownByAppVersion[input.context.appVersion, default: 0] >= perVersion { return .maxPerAppVersion }
        if limits.minHoursBetween > 0, let last = record.lastShownAt, now.timeIntervalSince(last) < limits.minHoursBetween * 3600 { return .minHoursBetween }
        if limits.afterDismissDays > 0, let dismissed = record.dismissedAt, now.timeIntervalSince(dismissed) < limits.afterDismissDays * 86400 { return .afterDismiss }
        if let completed = record.actionCompletedAt {
            guard let days = limits.afterActionDays else { return .afterAction }
            if now.timeIntervalSince(completed) < days * 86400 { return .afterAction }
        }
        if input.launchEvents.contains(where: { matches(limits.notAfterInLaunch, $0) }) { return .notAfterInLaunch }
        if input.sessionShown >= input.set.policy.maxPerSession { return .maxPerSession }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = input.context.timeZone
        let today = input.history.shownAt.filter { calendar.isDate($0, inSameDayAs: now) }.count
        if today >= input.set.policy.maxPerDay { return .maxPerDay }
        if let last = input.history.lastPopupAt, now.timeIntervalSince(last) < Double(input.set.policy.minMinutesBetween) * 60 {
            return .minMinutesBetween
        }
        return nil
    }

    private static func skipByProductLimit(_ campaign: Campaign, _ limit: CampaignOutcome.Limit, _ input: CampaignDecisionInput,
                                           reader: FactReader, counts: CampaignCountReader) async -> CampaignSkipReason? {
        guard let reason = CampaignSkipReason(productLimit: limit), input.sides[campaign.id] == nil,
              (input.history.campaigns[campaign.id]?.shownCount ?? 0) == 0 else { return nil }
        guard let audience = campaign.audience else { return reason }
        var evaluator = Evaluator(props: [:], reader: reader, segments: input.segments, counts: counts)
        return await evaluator.evaluate(audience, phase: .device) == Evaluator.Match.yes ? reason : nil
    }

    static let productLimits: Set<CampaignOutcome.Limit> = [.maxPerSession, .maxPerDay, .minMinutesBetween]

    public static func opensBySDK(_ placement: String) -> Bool {
        CampaignDeclineSignal.followUpPlacements.contains(placement) || placement == onEvent
    }

    public static let onEvent = "on_event"

    public static func remembersInLaunch(_ set: CampaignSet, _ event: CampaignObservedEvent) -> Bool {
        set.campaigns.contains { matches($0.limits.notAfterInLaunch, event) }
    }

    static func matches(_ forms: [CampaignLaunchEvent], _ event: CampaignObservedEvent) -> Bool {
        forms.contains { form in
            guard form.event == event.name else { return false }
            guard let condition = form.condition else { return true }
            return propsMatch(condition, event.props)
        }
    }

    static func propsMatch(_ condition: RuleCondition, _ props: [String: CampaignValue]) -> Bool {
        condition.holds(props: props.mapValues(\.json))
    }

    struct Content {
        let values: [String: CampaignResolvedValue]
        let params: [String]
        let screen: CampaignScreen?
    }

    static func resolveContent(_ campaign: Campaign, _ input: CampaignDecisionInput) -> Result<Content, CampaignSkipReason> {
        guard campaign.type == .screen else {
            return resolveValues(campaign, input).map { Content(values: $0.0, params: $0.1, screen: nil) }
        }
        guard let (screen, params) = screen(of: campaign, input) else { return .failure(.screenMissing) }
        return .success(Content(values: [:], params: params, screen: screen))
    }

    static func resolveValues(_ campaign: Campaign, _ input: CampaignDecisionInput)
        -> Result<([String: CampaignResolvedValue], [String]), CampaignSkipReason> {
        guard let placement = input.registry.placements[campaign.placement] else { return .failure(.missingLocale) }
        let values = campaign.values
        let textKey = campaign.textKey
        var resolved: [String: CampaignResolvedValue] = [:]
        var params: [String] = []
        func param(_ raw: JSONValue?, _ kind: CampaignParams.Kind) -> String? {
            guard let key = CampaignParams.key(raw), let value = input.params.read(key, kind) else { return nil }
            if !params.contains(key) { params.append(key) }
            return value
        }
        for (name, field) in placement.fields.sorted(by: { $0.key < $1.key }) {
            let raw = values[name]
            switch field.type {
            case .text:
                if let text = param(raw, .text) ?? pickText(raw?.object, lang: input.context.lang)
                    ?? textKey.flatMap({ input.texts("\($0).\(name)") }) {
                    resolved[name] = .text(text)
                } else if field.required {
                    return .failure(.missingLocale)
                }
            case .image:
                guard let raw, let image = CampaignImage(json: raw) else { continue }
                if case .url(let url, _, _) = image, !input.imagesReady.contains(url) { return .failure(.imageNotReady) }
                resolved[name] = .image(image)
            case .int: if let value = raw?.int { resolved[name] = .int(value) }
            case .bool: if let value = raw?.bool { resolved[name] = .bool(value) }
            case .string: if let value = param(raw, .string) ?? raw?.string { resolved[name] = .string(value) }
            }
        }
        return .success((resolved, params))
    }

    static func pickText(_ texts: [String: JSONValue]?, lang: String) -> String? {
        guard let texts else { return nil }
        if let text = texts[lang]?.string { return text }
        let base = String(lang.split(separator: "-").first ?? "")
        return base == lang ? nil : texts[base]?.string
    }
}

public enum CampaignScreenDecision: Sendable, Equatable {
    case show(CampaignScreenChoice)
    case holdout(campaign: String)
    case none
}

public struct CampaignScreenChoice: Sendable, Equatable, Hashable {
    public let campaign: String
    public let screen: CampaignScreen
    public let setVersion: Int
    public let placement: String
    public let params: [String]
    public let trigger: String
    public let paywall: CampaignPaywall?
    public let flow: ScreenFlow?

    public init(campaign: String, screen: CampaignScreen, setVersion: Int, placement: String, params: [String] = [],
                trigger: String? = nil, paywall: CampaignPaywall? = nil, flow: ScreenFlow? = nil) {
        self.campaign = campaign
        self.screen = screen
        self.setVersion = setVersion
        self.placement = placement
        self.params = params
        self.trigger = trigger ?? placement
        self.paywall = paywall
        self.flow = flow
    }

    func exposing(_ params: [String]) -> CampaignScreenChoice {
        CampaignScreenChoice(campaign: campaign, screen: screen, setVersion: setVersion, placement: placement, params: params,
                             trigger: trigger, paywall: paywall, flow: flow)
    }

    public func with(screen: CampaignScreen, params extra: [String] = []) -> CampaignScreenChoice {
        CampaignScreenChoice(campaign: campaign, screen: screen, setVersion: setVersion, placement: placement, params: params + extra,
                             trigger: trigger, paywall: paywall, flow: flow)
    }
}

public struct CampaignScreenRuling: Sendable {
    public var decision: CampaignScreenDecision
    public var outcomes: [String: CampaignOutcome]
    public var records: [CampaignEvent]
    public var eligible: [CampaignDecision.Eligible]
}

extension CampaignRules {
    public static func decideScreen(_ input: CampaignDecisionInput, placement: String,
                                    facts: @escaping @Sendable (String) async -> CampaignValue?) async -> CampaignScreenRuling {
        var ruling = CampaignScreenRuling(decision: .none, outcomes: [:], records: [], eligible: [])
        let set = input.set
        let version = set.version
        if let previewed = input.preview.choice(in: set, placement: placement, params: input.params) {
            ruling.outcomes[previewed.campaign] = .show
            ruling.decision = .show(previewed)
            return ruling
        }
        if input.now.timeIntervalSince(input.fetchedAt) > set.policy.cacheHours * 3600 { return ruling }
        let reader = FactReader(input: input, read: facts)
        let inGlobalHoldout = set.policy.globalHoldout
            && GlobalHoldout.side(project: set.project, person: input.person, internalDevice: input.internalDevice).side == .holdout
        var candidates: [(Campaign, CampaignScreen, [String])] = []
        var heldOut: [Campaign] = []
        let counts = CampaignCountReader(store: input.history.counts, event: input.event, now: input.now, timeZone: input.context.timeZone)
        for campaign in set.campaigns where campaign.type == .screen && campaign.placements.contains(placement) {
            if let inactive = inactive(campaign, input) {
                ruling.outcomes[campaign.id] = .inactive(inactive)
                continue
            }
            if let limit = limit(campaign, input), opensBySDK(placement) || !productLimits.contains(limit) {
                ruling.outcomes[campaign.id] = .limited(limit)
                if !inGlobalHoldout, campaign.signalWhere.map({ propsMatch($0, input.event.props) }) ?? true,
                   let reason = await skipByProductLimit(campaign, limit, input, reader: reader, counts: counts) {
                    ruling.records.append(.skipped(campaign.id, version: version, trigger: placement, reason: reason))
                }
                continue
            }
            if let audience = campaign.audience {
                var evaluator = Evaluator(props: [:], reader: reader, segments: input.segments, counts: counts)
                var result = await evaluator.evaluate(audience, phase: .device)
                if result == Evaluator.Match.deferred { result = await evaluator.evaluate(audience, phase: .full) }
                if evaluator.mismatch { ruling.records.append(.rejected(campaign.id, version: version, reason: .typeMismatch)) }
                if result != Evaluator.Match.yes {
                    ruling.outcomes[campaign.id] = evaluator.serverUnavailable ? .factUnavailable : .audience
                    continue
                }
            }
            if let signalWhere = campaign.signalWhere, !propsMatch(signalWhere, input.event.props) {
                ruling.outcomes[campaign.id] = .audience
                continue
            }
            if inGlobalHoldout {
                ruling.outcomes[campaign.id] = .globalHoldout
                heldOut.append(campaign)
                continue
            }
            guard let (screen, params) = screen(of: campaign, input) else {
                ruling.outcomes[campaign.id] = .inactive(.status)
                continue
            }
            let side = side(of: campaign, input)
            ruling.records.append(.eligible(campaign.id, version: version, trigger: placement, side: side,
                                            propensity: propensity(of: campaign, side: side, input), policyVersion: version))
            ruling.eligible.append(.init(campaign: campaign.id, trigger: placement, side: side))
            if side == .holdout {
                ruling.outcomes[campaign.id] = .heldOut
                heldOut.append(campaign)
                continue
            }
            candidates.append((campaign, screen, params))
        }
        candidates.sort { ranksBefore($0.0, $1.0) }
        if let (winner, screen, params) = candidates.first {
            ruling.outcomes[winner.id] = .show
            ruling.decision = .show(CampaignScreenChoice(campaign: winner.id, screen: screen, setVersion: version,
                                                         placement: placement, params: params, paywall: winner.paywall, flow: winner.flow))
            for (loser, _, _) in candidates.dropFirst() {
                ruling.outcomes[loser.id] = .lowerPriority
                ruling.records.append(.skipped(loser.id, version: version, trigger: placement, reason: .lowerPriority))
            }
        } else if let top = heldOut.sorted(by: ranksBefore).first {
            ruling.decision = .holdout(campaign: top.id)
        }
        return ruling
    }

    static func screen(of campaign: Campaign, _ input: CampaignDecisionInput) -> (CampaignScreen, [String])? {
        campaign.screen.flatMap { screen($0, set: input.set, params: input.params) }
    }

    public static func screen(_ ref: CampaignScreenRef, set: CampaignSet, params: CampaignParams) -> (CampaignScreen, [String])? {
        switch ref {
        case .id(let id):
            return set.screens[id].map { ($0, []) }
        case .param(let key):
            guard let id = params.read(key, .string), let screen = set.screens[id] else { return nil }
            return (screen, [key])
        }
    }
}

private actor FactReader {
    private let input: CampaignDecisionInput
    private let read: @Sendable (String) async -> CampaignValue?
    private var cache: [String: JSONValue?] = [:]
    private(set) var serverRead: [String] = []

    init(input: CampaignDecisionInput, read: @Sendable @escaping (String) async -> CampaignValue?) {
        self.input = input
        self.read = read
    }

    func source(of name: String) -> CampaignFactSource {
        input.registry.fact(name)?.source ?? .device
    }

    func lookup(_ name: String) async -> JSONValue? {
        if let cached = cache[name] { return cached }
        let lookup: JSONValue?
        if CampaignRegistry.sdkFacts[name] != nil {
            lookup = sdkFact(name)?.json
        } else {
            if source(of: name) == .server { serverRead.append(name) }
            lookup = await read(name)?.json
        }
        cache[name] = .some(lookup)
        return lookup
    }

    private func sdkFact(_ name: String) -> CampaignValue? {
        let context = input.context
        switch name {
        case "platform": return .string(context.platform)
        case "app_version": return .string(context.appVersion)
        case "build": return .string(context.build)
        case "channel": return .string(context.channel)
        case "lang": return .string(context.lang)
        case "region": return .string(context.region)
        case "days_since_first_seen": return .int(input.daysSinceFirstSeen)
        case "session_seconds": return .int(input.sessionSeconds)
        case "version_age_days":
            return CampaignRules.versionAgeDays(input.set, platform: context.platform, appVersion: context.appVersion, now: input.now)
                .map(CampaignValue.int)
        default: return input.deviceFacts[name]
        }
    }
}

private struct Evaluator {
    enum Phase { case device, full }
    enum Match { case yes, no, deferred }

    let props: [String: CampaignValue]
    let reader: FactReader?
    let segments: Set<String>
    var counts: CampaignCountReader? = nil
    var mismatch = false
    var serverUnavailable = false
    var countNotReady = false

    mutating func evaluate(_ condition: RuleCondition, phase: Phase) async -> Match {
        switch condition {
        case .all(let children):
            var deferred = false
            for child in children {
                switch await evaluate(child, phase: phase) {
                case .no: return .no
                case .deferred: deferred = true
                case .yes: break
                }
            }
            return deferred ? .deferred : .yes
        case .any(let children):
            var deferred = false
            for child in children {
                switch await evaluate(child, phase: phase) {
                case .yes: return .yes
                case .deferred: deferred = true
                case .no: break
                }
            }
            return deferred ? .deferred : .no
        case .segment(let id, let not):
            return segments.contains(id) != not ? .yes : .no
        case .count(let condition):
            guard let reading = counts?.reading(condition), case .value(let value) = reading else {
                countNotReady = true
                return .no
            }
            return condition.op.matches(value.map(JSONValue.int)) == true ? .yes : .no
        case .leaf(.prop(let name), let op):
            return compare(props[name]?.json, op)
        case .leaf(.fact(let name), let op):
            guard let reader else { return .no }
            let isServer = await reader.source(of: name) == .server
            if isServer && phase == .device { return .deferred }
            let lookup = await reader.lookup(name)
            let match = compare(lookup, op)
            if isServer, lookup == nil, match == .no { serverUnavailable = true }
            return match
        }
    }

    private mutating func compare(_ value: JSONValue?, _ op: RuleOperator) -> Match {
        guard let result = op.matches(value) else {
            mismatch = true
            return .no
        }
        return result ? .yes : .no
    }
}
