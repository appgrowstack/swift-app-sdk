import Foundation

public enum CampaignOutcome: Sendable, Equatable, CustomStringConvertible {
    case stale
    case rejected(CampaignRejectReason)
    case inactive(Inactive)
    case noTrigger
    case limited(Limit)
    case audience
    case factUnavailable
    case globalHoldout
    case heldOut
    case lowerPriority
    case missingLocale
    case imageNotReady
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
    }

    public var code: String {
        switch self {
        case .stale: "stale"
        case .rejected(let reason): "rejected:\(reason.rawValue)"
        case .inactive(let what): "inactive:\(what.rawValue)"
        case .noTrigger: "no_trigger"
        case .limited(let what): "limited:\(what.rawValue)"
        case .audience: "audience"
        case .factUnavailable: "fact_unavailable"
        case .globalHoldout: "global_holdout"
        case .heldOut: "held_out"
        case .lowerPriority: "lower_priority"
        case .missingLocale: "missing_locale"
        case .imageNotReady: "image_not_ready"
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
    public var assignment: CampaignAssignment?

    var assignmentInUse: CampaignAssignment { assignment ?? CampaignAssignment(id: person, source: "install_id") }

    public init(set: CampaignSet, registry: CampaignRegistry, fetchedAt: Date, now: Date, context: CampaignContext,
                internalDevice: Bool = false, person: String, daysSinceFirstSeen: Int, sessionSeconds: Int = 0,
                history: CampaignHistory, sessionShown: Int, launchEvents: [CampaignObservedEvent] = [],
                event: CampaignObservedEvent,
                texts: @escaping @Sendable (String) -> String? = { _ in nil },
                imagesReady: Set<URL> = [], sides: [String: CampaignSide] = [:], segments: Set<String> = [],
                assignment: CampaignAssignment? = nil) {
        self.set = set
        self.registry = registry
        self.fetchedAt = fetchedAt
        self.now = now
        self.context = context
        self.internalDevice = internalDevice
        self.person = person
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
        self.assignment = assignment
    }
}

public struct CampaignDecision: Sendable {
    public struct Selection: Sendable {
        public let campaign: Campaign
        public let trigger: String
        public let waitSeconds: Int
        public let values: [String: CampaignResolvedValue]
        public let variant: String?
    }

    public struct Eligible: Sendable, Equatable {
        public let campaign: String
        public let trigger: String
        public let side: CampaignSide
        public let variant: String?
    }

    public var shown: Selection?
    public var outcomes: [String: CampaignOutcome]
    public var records: [CampaignEvent]
    public var serverFactsRead: [String]
    public var eligible: [Eligible]
}

public struct CampaignRecheck: Sendable {
    public var outcome: CampaignOutcome
    public var shown: CampaignDecision.Selection?
    public var records: [CampaignEvent]
}

package enum CampaignRules {
    public static func decide(_ input: CampaignDecisionInput,
                              facts: @escaping @Sendable (String) async -> CampaignValue?) async -> CampaignDecision {
        var decision = CampaignDecision(shown: nil, outcomes: [:], records: [], serverFactsRead: [], eligible: [])
        let set = input.set
        let version = set.version

        let age = input.now.timeIntervalSince(input.fetchedAt)
        if age > set.policy.cacheHours * 3600 {
            for campaign in set.campaigns { decision.outcomes[campaign.id] = .stale }
            decision.records.append(.stale(version: version, hours: Int(age / 3600)))
            return decision
        }

        let reader = FactReader(input: input, read: facts)
        let inGlobalHoldout = set.policy.globalHoldout && !input.internalDevice
            && CampaignHash.globalUnit(project: set.project, person: input.person) < CampaignHash.globalHoldout
        var candidates: [(Campaign, CampaignTrigger, CampaignVariant?)] = []

        for campaign in set.campaigns where campaign.type != .screen {
            if let inactive = inactive(campaign, input) {
                decision.outcomes[campaign.id] = .inactive(inactive)
                continue
            }
            var props = Evaluator(props: input.event.props, reader: nil, segments: input.segments)
            var matched: CampaignTrigger?
            for trigger in campaign.triggers where trigger.event == input.event.name {
                if let condition = trigger.condition {
                    guard await props.evaluate(condition, phase: .full) == Evaluator.Match.yes else { continue }
                }
                if trigger.event == appUpdated, !updatedAcross(campaign, input) { continue }
                matched = trigger
                break
            }
            if props.mismatch { decision.records.append(.rejected(campaign.id, version: version, reason: .typeMismatch)) }
            guard let trigger = matched else {
                decision.outcomes[campaign.id] = .noTrigger
                continue
            }
            if let limit = limit(campaign, input) {
                decision.outcomes[campaign.id] = .limited(limit)
                continue
            }
            if let audience = campaign.audience {
                var evaluator = Evaluator(props: [:], reader: reader, segments: input.segments)
                var result = await evaluator.evaluate(audience, phase: .device)
                if result == Evaluator.Match.deferred { result = await evaluator.evaluate(audience, phase: .full) }
                if evaluator.mismatch { decision.records.append(.rejected(campaign.id, version: version, reason: .typeMismatch)) }
                if result != Evaluator.Match.yes {
                    if evaluator.serverUnavailable {
                        decision.outcomes[campaign.id] = .factUnavailable
                        decision.records.append(.skipped(campaign.id, version: version, trigger: trigger.id, reason: .factUnavailable))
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
            let allocation = allocation(of: campaign, in: set)
            var variant: CampaignVariant?
            var propensity: Double = input.internalDevice ? (side == .treatment ? 1 : 0)
                : (side == .holdout ? campaign.holdout : 1 - campaign.holdout)
            if side == .treatment, let allocation, let variants = campaign.variants {
                let index = CampaignHash.variantIndex(project: set.project, assignmentID: input.assignmentInUse.id, campaign: campaign.id,
                                                      weights: allocation.weights, internalDevice: input.internalDevice)
                variant = variants[index]
                if !input.internalDevice {
                    let total = allocation.weights.reduce(0, +)
                    propensity = (1 - campaign.holdout) * Double(allocation.weights[index]) / Double(total)
                }
            }
            decision.records.append(.eligible(campaign.id, version: version, trigger: trigger.id, side: side,
                                              variant: variant?.id, assignmentSource: variant.map { _ in input.assignmentInUse.source },
                                              propensity: CampaignHash.round6(propensity),
                                              policyVersion: allocation?.policyVersion ?? version))
            decision.eligible.append(.init(campaign: campaign.id, trigger: trigger.id, side: side, variant: variant?.id))
            if side == .holdout {
                decision.outcomes[campaign.id] = .heldOut
                continue
            }
            candidates.append((campaign, trigger, variant))
        }
        decision.serverFactsRead = await reader.serverRead

        candidates.sort { ranksBefore($0.0, $1.0) }
        guard let (winner, trigger, variant) = candidates.first else { return decision }
        for (loser, loserTrigger, _) in candidates.dropFirst() {
            decision.outcomes[loser.id] = .lowerPriority
            decision.records.append(.skipped(loser.id, version: version, trigger: loserTrigger.id, reason: .lowerPriority))
        }
        switch resolveValues(winner, input, variant: variant) {
        case .success(let values):
            decision.outcomes[winner.id] = .show
            decision.shown = .init(campaign: winner, trigger: trigger.id, waitSeconds: trigger.waitSeconds, values: values,
                                   variant: variant?.id)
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
        let variant = campaign.variants?.first { $0.id == selection.variant }
        switch resolveValues(campaign, input, variant: variant) {
        case .success(let values):
            let wait = campaign.triggers.first { $0.id == selection.trigger }?.waitSeconds ?? selection.waitSeconds
            return .init(outcome: .show, shown: .init(campaign: campaign, trigger: selection.trigger, waitSeconds: wait, values: values,
                                                      variant: variant?.id), records: [])
        case .failure(let reason):
            return .init(outcome: CampaignOutcome(reason), shown: nil,
                         records: [.skipped(id, version: version, trigger: selection.trigger, reason: reason)])
        }
    }

    static func side(of campaign: Campaign, _ input: CampaignDecisionInput) -> CampaignSide {
        if input.internalDevice { return .treatment }
        if let side = input.sides[campaign.id] { return side }
        return CampaignHash.side(project: input.set.project, person: input.person, campaign: campaign.id,
                                 holdout: campaign.holdout, internalDevice: false)
    }

    static func allocation(of campaign: Campaign, in set: CampaignSet) -> CampaignAllocation? {
        guard let variants = campaign.variants else { return nil }
        return set.allocations[campaign.id] ?? CampaignAllocation(weights: variants.map { _ in 1 }, policyVersion: set.version)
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
              let from = CampaignVersion(text) else { return false }
        return from < range.min
    }

    public static func versionAgeDays(_ set: CampaignSet, platform: String, appVersion: String, now: Date) -> Int? {
        guard let version = CampaignVersion(appVersion),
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
                  let version = CampaignVersion(context.appVersion), range.contains(version) else { return .appVersion }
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
        if let last = record.lastShownAt, now.timeIntervalSince(last) < limits.minHoursBetween * 3600 { return .minHoursBetween }
        if let dismissed = record.dismissedAt, now.timeIntervalSince(dismissed) < limits.afterDismissDays * 86400 { return .afterDismiss }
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
        return nil
    }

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

    private static func propsMatch(_ condition: CampaignCondition, _ props: [String: CampaignValue]) -> Bool {
        switch condition {
        case .all(let children): children.allSatisfy { propsMatch($0, props) }
        case .any(let children): children.contains { propsMatch($0, props) }
        case .leaf(.prop(let name), let op): op.matches(props[name].map(CampaignLookup.value) ?? .unavailable) ?? false
        case .leaf(.fact, _), .segment: false
        }
    }

    static func resolveValues(_ campaign: Campaign, _ input: CampaignDecisionInput, variant: CampaignVariant? = nil)
        -> Result<[String: CampaignResolvedValue], CampaignSkipReason> {
        guard let placement = input.registry.placements[campaign.placement] else { return .failure(.missingLocale) }
        let values = variant.map { campaign.values.merging($0.values) { $1 } } ?? campaign.values
        let textKey = variant?.textKey ?? campaign.textKey
        var resolved: [String: CampaignResolvedValue] = [:]
        for (name, field) in placement.fields {
            let raw = values[name]
            switch field.type {
            case .text:
                if let text = pickText(raw?.object, lang: input.context.lang)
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
            case .string: if let value = raw?.string { resolved[name] = .string(value) }
            }
        }
        return .success(resolved)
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
    public let variant: String
    public let screen: CampaignScreen
    public let setVersion: Int
    public let placement: String

    public init(campaign: String, variant: String, screen: CampaignScreen, setVersion: Int, placement: String) {
        self.campaign = campaign
        self.variant = variant
        self.screen = screen
        self.setVersion = setVersion
        self.placement = placement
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
        if input.now.timeIntervalSince(input.fetchedAt) > set.policy.cacheHours * 3600 { return ruling }
        let reader = FactReader(input: input, read: facts)
        let inGlobalHoldout = set.policy.globalHoldout && !input.internalDevice
            && CampaignHash.globalUnit(project: set.project, person: input.person) < CampaignHash.globalHoldout
        var candidates: [(Campaign, CampaignScreenVariant)] = []
        var heldOut: [Campaign] = []
        for campaign in set.campaigns where campaign.type == .screen && campaign.placements.contains(placement) {
            if let inactive = inactive(campaign, input) {
                ruling.outcomes[campaign.id] = .inactive(inactive)
                continue
            }
            if let limit = limit(campaign, input), ![.maxPerSession, .maxPerDay].contains(limit) {
                ruling.outcomes[campaign.id] = .limited(limit)
                continue
            }
            if let audience = campaign.audience {
                var evaluator = Evaluator(props: [:], reader: reader, segments: input.segments)
                var result = await evaluator.evaluate(audience, phase: .device)
                if result == Evaluator.Match.deferred { result = await evaluator.evaluate(audience, phase: .full) }
                if evaluator.mismatch { ruling.records.append(.rejected(campaign.id, version: version, reason: .typeMismatch)) }
                if result != Evaluator.Match.yes {
                    ruling.outcomes[campaign.id] = evaluator.serverUnavailable ? .factUnavailable : .audience
                    continue
                }
            }
            if inGlobalHoldout {
                ruling.outcomes[campaign.id] = .globalHoldout
                heldOut.append(campaign)
                continue
            }
            let weights = screenWeights(of: campaign, in: set)
            guard weights.contains(where: { $0 > 0 }) else {
                ruling.outcomes[campaign.id] = .inactive(.status)
                continue
            }
            let side = side(of: campaign, input)
            var variant: CampaignScreenVariant?
            var propensity: Double = input.internalDevice ? (side == .treatment ? 1 : 0)
                : (side == .holdout ? campaign.holdout : 1 - campaign.holdout)
            if side == .treatment {
                let index = CampaignHash.variantIndex(project: set.project, assignmentID: input.assignmentInUse.id, campaign: campaign.id,
                                                      weights: weights, internalDevice: input.internalDevice)
                variant = campaign.screenVariants[index]
                if !input.internalDevice {
                    propensity = (1 - campaign.holdout) * Double(weights[index]) / Double(weights.reduce(0, +))
                }
            }
            let policyVersion = campaign.autoAllocation ? (set.allocations[campaign.id]?.policyVersion ?? version) : version
            ruling.records.append(.eligible(campaign.id, version: version, trigger: placement, side: side, variant: variant?.id,
                                            assignmentSource: variant.map { _ in input.assignmentInUse.source },
                                            propensity: CampaignHash.round6(propensity), policyVersion: policyVersion))
            ruling.eligible.append(.init(campaign: campaign.id, trigger: placement, side: side, variant: variant?.id))
            if side == .holdout {
                ruling.outcomes[campaign.id] = .heldOut
                heldOut.append(campaign)
                continue
            }
            candidates.append((campaign, variant!))
        }
        candidates.sort { ranksBefore($0.0, $1.0) }
        if let (winner, variant) = candidates.first, let screen = set.screens[variant.screen] {
            if let top = heldOut.sorted(by: ranksBefore).first, ranksBefore(top, winner) {
                ruling.decision = .holdout(campaign: top.id)
            } else {
                ruling.outcomes[winner.id] = .show
                ruling.decision = .show(CampaignScreenChoice(campaign: winner.id, variant: variant.id, screen: screen,
                                                             setVersion: version, placement: placement))
            }
            for (loser, _) in candidates.dropFirst() { ruling.outcomes[loser.id] = .lowerPriority }
        } else if let top = heldOut.sorted(by: ranksBefore).first {
            ruling.decision = .holdout(campaign: top.id)
        }
        return ruling
    }

    static func screenWeights(of campaign: Campaign, in set: CampaignSet) -> [Int] {
        if campaign.autoAllocation, let allocation = set.allocations[campaign.id] { return allocation.weights }
        return campaign.screenVariants.map(\.weight)
    }
}

private actor FactReader {
    private let input: CampaignDecisionInput
    private let read: @Sendable (String) async -> CampaignValue?
    private var cache: [String: CampaignLookup] = [:]
    private(set) var serverRead: [String] = []

    init(input: CampaignDecisionInput, read: @Sendable @escaping (String) async -> CampaignValue?) {
        self.input = input
        self.read = read
    }

    func source(of name: String) -> CampaignFactSource {
        input.registry.fact(name)?.source ?? .device
    }

    func lookup(_ name: String) async -> CampaignLookup {
        if let cached = cache[name] { return cached }
        let lookup: CampaignLookup
        if CampaignRegistry.sdkFacts[name] != nil {
            lookup = sdkFact(name).map(CampaignLookup.value) ?? .unavailable
        } else {
            if source(of: name) == .server { serverRead.append(name) }
            lookup = await read(name).map(CampaignLookup.value) ?? .unavailable
        }
        cache[name] = lookup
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
        default: return nil
        }
    }
}

private struct Evaluator {
    enum Phase { case device, full }
    enum Match { case yes, no, deferred }

    let props: [String: CampaignValue]
    let reader: FactReader?
    let segments: Set<String>
    var mismatch = false
    var serverUnavailable = false

    mutating func evaluate(_ condition: CampaignCondition, phase: Phase) async -> Match {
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
        case .leaf(.prop(let name), let op):
            return compare(props[name].map(CampaignLookup.value) ?? .unavailable, op)
        case .leaf(.fact(let name), let op):
            guard let reader else { return .no }
            let isServer = await reader.source(of: name) == .server
            if isServer && phase == .device { return .deferred }
            let lookup = await reader.lookup(name)
            let match = compare(lookup, op)
            if isServer, lookup == .unavailable, match == .no { serverUnavailable = true }
            return match
        }
    }

    private mutating func compare(_ lookup: CampaignLookup, _ op: CampaignCondition.Operator) -> Match {
        guard let result = op.matches(lookup) else {
            mismatch = true
            return .no
        }
        return result ? .yes : .no
    }
}

public struct CampaignAssignment: Sendable, Hashable {
    public let id: String
    public let source: String

    public init(id: String, source: String) {
        self.id = id
        self.source = source
    }
}
