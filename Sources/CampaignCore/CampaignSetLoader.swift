import ExperimentCore
import Foundation
import PurchasesCore
import RulesCore

package enum CampaignSetLoader {
    public static let schemaVersion = 1
    static let maxDelaySeconds = 30
    static let maxScreenTriggers = 10
    static let overlayDismissSeconds = 3...10
    static let defaultOverlayDismissSeconds = 6

    public struct Rejection: Sendable, Equatable {
        public let campaign: String
        public let reason: CampaignRejectReason
    }

    public enum Result: Sendable, Equatable {
        case loaded(CampaignSet, rejections: [Rejection])
        case unusable(version: Int, reason: CampaignRejectReason)
    }

    public static func load(_ data: Data, registry: CampaignRegistry) -> Result {
        guard let root = JSONValue.parse(data)?.object else { return .unusable(version: 0, reason: .parseError) }
        let version = root["version"]?.int ?? 0
        guard let schema = root["schema_version"]?.int else { return .unusable(version: version, reason: .invalid) }
        guard schema <= schemaVersion else { return .unusable(version: version, reason: .schemaTooNew) }
        guard let project = root["project"]?.string, let number = root["version"]?.int, number >= 0,
              let items = root["campaigns"]?.array,
              let targets = targetsOf(root["targets"]) else { return .unusable(version: version, reason: .invalid) }

        var screenItems: [JSONValue] = []
        if let raw = root["screen_campaigns"] {
            guard let array = raw.array else { return .unusable(version: version, reason: .invalid) }
            screenItems = array
        }
        let screens = screensOf(root["screens"])
        let offers = offersOf(root["offers"])
        var campaigns: [Campaign] = []
        var rejections: [Rejection] = []
        var seen: Set<String> = []
        let tagged = items.map { ($0, false) } + screenItems.map { ($0, true) }
        for (item, isScreen) in tagged {
            do throws(CampaignRejection) {
                let campaign = try parseCampaign(item, registry: registry, targets: targets, screens: screens, offers: offers, screen: isScreen)
                guard seen.insert(campaign.id).inserted else { throw CampaignRejection.invalid }
                campaigns.append(campaign)
            } catch {
                rejections.append(Rejection(campaign: rejectedID(item), reason: error.reason))
            }
        }
        var set = CampaignSet(project: project, version: version, policy: policy(root["policy"]), targets: targets, campaigns: campaigns,
                              releases: releasesOf(root["releases"]), screens: screens, priceTiers: priceTiersOf(root["pricing"]))
        set.catalog = catalogOf(root)
        set.legal = legalOf(root["legal"])
        set.placements = placementsOf(root["placements"])
        set.offers = offers
        return .loaded(set, rejections: rejections)
    }

    private static func catalogOf(_ root: [String: JSONValue]) -> PurchaseCatalog {
        var paywall: [String: Any] = [:]
        if let offerings = root["offerings"] { paywall["offerings"] = offerings.foundation }
        if let entitlement = root["entitlement"]?.string { paywall["entitlement"] = entitlement }
        return (try? PurchaseCatalog(paywall: paywall)) ?? .empty
    }

    private static func legalOf(_ json: JSONValue?) -> CampaignLegal? {
        guard let object = json?.object, let terms = object["terms"]?.string.flatMap(httpsURL),
              let privacy = object["privacy"]?.string.flatMap(httpsURL) else { return nil }
        return CampaignLegal(terms: terms, privacy: privacy)
    }

    private static func httpsURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    private static func placementsOf(_ json: JSONValue?) -> [String: PaywallGate] {
        var placements: [String: PaywallGate] = [:]
        for (name, value) in json?.object ?? [:] {
            guard isName(name), let gate = value.object?["fallback_gate"]?.string.flatMap(PaywallGate.init(rawValue:)) else { continue }
            placements[name] = gate
        }
        return placements
    }

    private static func offersOf(_ json: JSONValue?) -> [CampaignTimedOffer] {
        (json?.array ?? []).compactMap { item in
            guard let object = item.object, let id = object["id"]?.string, !id.isEmpty,
                  let offering = object["offering"]?.string.map({ OfferingID(rawValue: $0) }), offering.isValid,
                  let minutes = object["window_minutes"]?.int, (1...10080).contains(minutes) else { return nil }
            let store = object["store_offer"]?.object.map { raw in
                CampaignTimedOffer.StoreOffer(ios: raw["ios"]?.string, android: raw["android"]?.string)
            }
            return CampaignTimedOffer(id: id, offering: offering, windowMinutes: minutes, storeOffer: store)
        }
    }

    private static func screensOf(_ json: JSONValue?) -> [String: CampaignScreen] {
        guard let object = json?.object else { return [:] }
        let kinds: Set<String> = ["paywall", "fullscreen", "sheet", "modal", "card", "banner"]
        var screens: [String: CampaignScreen] = [:]
        for (id, value) in object {
            guard isName(id), let entry = value.object,
                  let sha = entry["sha256"]?.string, sha.count == 64,
                  sha.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }),
                  let kind = entry["kind"]?.string, kinds.contains(kind) else { continue }
            var minHost: String?
            if let raw = entry["min_host"] {
                guard let platforms = raw.object else { continue }
                if let ios = platforms["ios"] {
                    guard let text = ios.string, AppVersion(text) != nil else { continue }
                    minHost = text
                }
            }
            let fallback = entry["fallback"]?.string ?? "skip"
            guard fallback == "skip" || isName(fallback) else { continue }
            let facts = entry["facts"]?.array?.compactMap(\.string) ?? []
            let swipe = entry["dismiss"]?.object?["swipe"]?.bool ?? true
            let overlay = kind == "banner" && entry["presentation"]?.string == "overlay"
            let presentation = overlay ? "overlay" : entry["presentation"]?.string == "sheet" ? "sheet" : "full"
            let dismissAfter = overlay
                ? entry["dismiss"]?.object?["after_seconds"]?.int.flatMap { overlayDismissSeconds.contains($0) ? $0 : nil }
                    ?? defaultOverlayDismissSeconds
                : nil
            let script = entry["script_sha256"]?.string.flatMap { text in
                text.count == 44 && text.hasSuffix("=") && Data(base64Encoded: text)?.count == 32 ? text : nil
            }
            let close = entry["close"]?.string.flatMap { ["start", "end"].contains($0) ? $0 : nil }
            screens[id] = CampaignScreen(id: id, sha256: sha, kind: kind, minHost: minHost, fallback: fallback, facts: facts, swipe: swipe,
                                         presentation: presentation, bytes: entry["bytes"]?.int, scriptSHA256: script, close: close,
                                         dismissAfterSeconds: dismissAfter, surface: entry["surface"].flatMap(ScreenSurfaceSpec.init(json:)))
        }
        return screens
    }

    private static func priceTiersOf(_ json: JSONValue?) -> [CampaignPriceTier] {
        guard let items = json?.object?["tiers"]?.array else { return [] }
        return items.compactMap { item in
            guard let tier = item.object, let id = tier["id"]?.string, !id.isEmpty,
                  let offering = tier["offering"]?.string, !offering.isEmpty else { return nil }
            return CampaignPriceTier(id: id, offering: offering, isDefault: tier["default"]?.bool ?? false)
        }
    }

    private static func releasesOf(_ json: JSONValue?) -> [String: [CampaignRelease]] {
        guard let object = json?.object else { return [:] }
        var releases: [String: [CampaignRelease]] = [:]
        for (platform, value) in object {
            guard let items = value.array else { continue }
            releases[platform] = items.compactMap { item in
                guard let row = item.object,
                      let version = row["version"]?.string.flatMap(AppVersion.init(appVersion:)),
                      let releasedAt = row["released_at"]?.int,
                      let halted = row["halted"]?.bool else { return nil }
                return CampaignRelease(version: version, releasedAt: Date(timeIntervalSince1970: Double(releasedAt) / 1000),
                                       halted: halted)
            }
        }
        return releases
    }

    private static func rejectedID(_ item: JSONValue) -> String {
        guard let id = item.object?["id"]?.string, isCampaignID(id) else { return "_invalid" }
        return id
    }

    private static func targetsOf(_ json: JSONValue?) -> [String: CampaignTarget]? {
        guard let object = json?.object else { return nil }
        var targets: [String: CampaignTarget] = [:]
        for (id, value) in object {
            guard let target = value.object, let name = target["name"]?.string, !name.isEmpty else { continue }
            targets[id] = CampaignTarget(
                id: id, name: name,
                appStoreID: target["ios"]?.object?["asc_app_id"]?.string,
                playPackage: target["android"]?.object?["package"]?.string
            )
        }
        return targets
    }

    private static func policy(_ json: JSONValue?) -> CampaignPolicy {
        let object = json?.object ?? [:]
        let defaults = CampaignPolicy()
        return CampaignPolicy(
            maxPerSession: object["max_per_session"]?.int.flatMap { $0 >= 1 ? $0 : nil } ?? defaults.maxPerSession,
            maxPerDay: object["max_per_day"]?.int.flatMap { $0 >= 1 ? $0 : nil } ?? defaults.maxPerDay,
            minMinutesBetween: object["min_minutes_between"]?.int.flatMap { $0 >= 0 ? $0 : nil } ?? defaults.minMinutesBetween,
            cacheHours: object["cache_hours"]?.number.flatMap { $0 > 0 ? $0 : nil } ?? defaults.cacheHours,
            globalHoldout: object["global_holdout"]?.bool ?? false
        )
    }

    static func isCampaignID(_ id: String) -> Bool {
        (3...40).contains(id.count) && id.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    static func isName(_ name: String) -> Bool {
        (1...40).contains(name.count) && name.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }

    private static func parseCampaign(_ json: JSONValue, registry: CampaignRegistry, targets: [String: CampaignTarget],
                                      screens: [String: CampaignScreen], offers: [CampaignTimedOffer], screen: Bool) throws(CampaignRejection) -> Campaign {
        guard let object = json.object else { throw .invalid }
        let isScreenType = object["type"]?.string == CampaignType.screen.rawValue
        guard isScreenType == screen else { throw .invalid }
        if isScreenType {
            return try parseScreenCampaign(object, registry: registry, screens: screens, offers: offers)
        }
        guard let schema = object["schema_version"]?.int else { throw .invalid }
        guard schema <= schemaVersion else { throw .init(.schemaTooNew) }

        guard let id = object["id"]?.string, isCampaignID(id),
              let type = object["type"]?.string.flatMap(CampaignType.init(rawValue:)),
              let status = object["status"]?.string, ["active", "paused", "draft"].contains(status),
              let title = object["title"]?.string,
              object["purpose"]?.string != nil,
              let priority = object["priority"]?.int,
              let platforms = object["platforms"]?.array?.compactMap(\.string), !platforms.isEmpty,
              let appVersion = AppVersionRange.platforms(object["app_version"]),
              let goals = object["goals"]?.array, !goals.isEmpty,
              let layer = object["layer"]?.string, ExperimentLayer.isName(layer),
              case .some(let holdout) = holdoutOf(object["holdout"])
        else { throw .invalid }

        let channels = try channelsOf(object["channels"])
        let startsAt = try timestamp(object, "starts_at")
        let endsAt = try timestamp(object, "ends_at")
        let triggers = try triggersOf(object["triggers"], registry: registry)
        let audience = try audienceOf(object["audience"], registry: registry)
        let limits = try limitsOf(object["limits"], registry: registry)
        let (placement, values, textKey) = try showOf(object["show"], registry: registry)
        let onTap = try onTapOf(object["on_tap"], registry: registry, targets: targets)

        return Campaign(
            id: id, type: type, title: title, priority: priority, placement: placement, status: status,
            platforms: platforms, appVersion: appVersion, channels: channels,
            startsAt: startsAt, endsAt: endsAt, triggers: triggers, audience: audience, limits: limits,
            layer: layer, holdout: holdout, values: values, textKey: textKey, onTap: onTap,
            placements: [], screen: nil
        )
    }

    private static func parseScreenCampaign(_ object: [String: JSONValue], registry: CampaignRegistry,
                                            screens: [String: CampaignScreen], offers: [CampaignTimedOffer]) throws(CampaignRejection) -> Campaign {
        if let schema = object["schema_version"] {
            guard let number = schema.int else { throw .invalid }
            guard number <= schemaVersion else { throw .init(.schemaTooNew) }
        }
        guard let id = object["id"]?.string, isCampaignID(id) || isName(id),
              let status = object["status"]?.string, ["active", "paused", "draft"].contains(status),
              let placementItems = object["placements"]?.array, !placementItems.isEmpty,
              (object["screen"] == nil) != (object["flow"] == nil) else { throw .invalid }
        let placements = placementItems.compactMap(\.string)
        guard placements.count == placementItems.count, placements.allSatisfy(isName) else { throw .invalid }
        let flow = try object["flow"].map { (raw: JSONValue) throws(CampaignRejection) -> ScreenFlow in try flowOf(raw, screens: screens, offers: offers) }
        let screen: CampaignScreenRef
        if let flow {
            guard let start = flow.steps[flow.start] else { throw .invalid }
            screen = start.screen
        } else {
            screen = try screenRefOf(object["screen"], screens: screens)
        }
        let paywall = try object["paywall"].map { (raw: JSONValue) throws(CampaignRejection) -> CampaignPaywall in try paywallOf(raw) }
        guard let layer = object["layer"]?.string, ExperimentLayer.isName(layer),
              case .some(let holdout) = holdoutOf(object["holdout"]) else { throw .invalid }
        var priority = 0
        if let raw = object["priority"] {
            guard let number = raw.int else { throw .invalid }
            priority = number
        }
        var platforms = ["ios", "android"]
        if let raw = object["platforms"] {
            guard let items = raw.array, !items.isEmpty else { throw .invalid }
            platforms = items.compactMap(\.string)
            guard platforms.count == items.count else { throw .invalid }
        }
        var appVersion: [String: AppVersionRange]?
        if let raw = object["app_version"] {
            guard let ranges = AppVersionRange.platforms(raw) else { throw .invalid }
            appVersion = ranges
        }
        let audience: RuleCondition?
        if let raw = object["audience"], !raw.isNull {
            audience = try condition(raw, .facts(allowsCounts: true))
        } else {
            audience = nil
        }
        let signalWhere: RuleCondition?
        if let raw = object["signal_where"], !raw.isNull {
            signalWhere = try condition(raw, .props)
        } else {
            signalWhere = nil
        }
        let limits = object["limits"] == nil
            ? CampaignLimits(maxShown: .max, maxPerAppVersion: nil, minHoursBetween: 0, afterDismissDays: 0, afterActionDays: 0,
                             notAfterInLaunch: [])
            : try limitsOf(object["limits"], registry: registry)
        var triggers: [CampaignTrigger] = []
        if placements.contains(CampaignRules.onEvent) || object["triggers"] != nil {
            guard placements == [CampaignRules.onEvent], let items = object["triggers"]?.array, items.count <= maxScreenTriggers,
                  appVersion != nil, object["limits"].map({ !$0.isNull }) == true, object["priority"]?.int != nil else { throw .invalid }
            _ = try timestamp(object, "starts_at")
            _ = try timestamp(object, "ends_at")
            triggers = try triggersOf(object["triggers"], registry: registry)
        }
        return Campaign(
            id: id, type: .screen, title: object["title"]?.string ?? "", priority: priority, placement: "", status: status,
            platforms: platforms, appVersion: appVersion, channels: try channelsOf(object["channels"]),
            startsAt: object["starts_at"] == nil ? nil : try timestamp(object, "starts_at"),
            endsAt: object["ends_at"] == nil ? nil : try timestamp(object, "ends_at"),
            triggers: triggers, audience: audience, limits: limits, layer: layer, holdout: holdout, values: [:], textKey: nil,
            onTap: .none, placements: placements, screen: screen, signalWhere: signalWhere, paywall: paywall, flow: flow
        )
    }

    private static func screenRefOf(_ json: JSONValue?, screens: [String: CampaignScreen]) throws(CampaignRejection) -> CampaignScreenRef {
        guard let json else { throw .invalid }
        if let key = CampaignParams.key(json) { return .param(key) }
        guard let id = json.string, isName(id) else { throw .invalid }
        guard screens[id] != nil else { throw .init(.unknownScreen) }
        return .id(id)
    }

    private static func paywallOf(_ json: JSONValue) throws(CampaignRejection) -> CampaignPaywall {
        guard let object = json.object, Set(object.keys).isSubset(of: ["gate", "close_button", "offering"]) else { throw .invalid }
        var paywall = CampaignPaywall()
        if let raw = object["gate"] {
            guard let gate = raw.string.flatMap(PaywallGate.init(rawValue:)) else { throw .init(.unknownValue) }
            paywall.gate = gate
        }
        if let raw = object["close_button"] {
            guard let button = raw.string.flatMap(PaywallCloseButton.init(rawValue:)) else { throw .init(.unknownValue) }
            paywall.closeButton = button
        }
        if let raw = object["offering"] {
            guard let offering = raw.string.map({ OfferingID(rawValue: $0) }), offering.isValid else { throw .invalid }
            paywall.offering = offering
        }
        return paywall
    }

    private static func flowOf(_ json: JSONValue, screens: [String: CampaignScreen], offers: [CampaignTimedOffer]) throws(CampaignRejection) -> ScreenFlow {
        guard let object = json.object, let start = object["start"]?.string, let rawSteps = object["steps"]?.object,
              !rawSteps.isEmpty, rawSteps.count <= ScreenFlow.maxSteps else { throw .invalid }
        var steps: [String: ScreenFlowStep] = [:]
        for (id, value) in rawSteps {
            guard isName(id), let step = value.object else { throw .invalid }
            let screen = try screenRefOf(step["screen"], screens: screens)
            var next: [String: String] = [:]
            for (result, target) in step["next"]?.object ?? [:] {
                guard ScreenFlow.isBridgeName(result), let target = target.string else { throw .invalid }
                next[result] = target
            }
            var offering: OfferingID?
            if let raw = step["offering"] {
                guard let name = raw.string.map({ OfferingID(rawValue: $0) }), name.isValid else { throw .invalid }
                offering = name
            }
            steps[id] = ScreenFlowStep(screen: screen, offering: offering, offer: step["offer"]?.string, next: next)
        }
        let flow = ScreenFlow(start: start, steps: steps)
        guard flow.check(offers: offers).isEmpty else { throw .invalid }
        return flow
    }

    private static func holdoutOf(_ json: JSONValue?) -> ExperimentBuckets?? {
        guard let json else { return nil }
        if json.isNull { return .some(nil) }
        guard let pair = json.array, pair.count == 2, let from = pair[0].int, let to = pair[1].int,
              let range = ExperimentHoldout.range(from: from, to: to) else { return nil }
        return .some(range)
    }

    private static func channelsOf(_ json: JSONValue?) throws(CampaignRejection) -> [String] {
        guard let json else { return ["appstore", "play"] }
        guard let items = json.array, !items.isEmpty else { throw .invalid }
        let channels = items.compactMap(\.string)
        guard channels.count == items.count else { throw .invalid }
        return channels
    }

    private static func timestamp(_ object: [String: JSONValue], _ key: String) throws(CampaignRejection) -> Date? {
        guard let value = object[key] else { throw .invalid }
        if value.isNull { return nil }
        guard let text = value.string, let date = CampaignTime.parse(text) else { throw .invalid }
        return date
    }

    private static func triggersOf(_ json: JSONValue?, registry: CampaignRegistry) throws(CampaignRejection) -> [CampaignTrigger] {
        guard let items = json?.array, !items.isEmpty else { throw .invalid }
        var triggers: [CampaignTrigger] = []
        for item in items {
            guard let object = item.object, let id = object["id"]?.string, isName(id),
                  let event = object["event"]?.string, !event.isEmpty,
                  let wait = object["wait_seconds"]?.int, (0...600).contains(wait),
                  let whereValue = object["where"] else { throw .invalid }
            var delay = 0
            if let raw = object["delay_seconds"] {
                guard let seconds = raw.int, (0...maxDelaySeconds).contains(seconds) else { throw .invalid }
                delay = seconds
            }
            let condition = whereValue.isNull ? nil : try Self.condition(whereValue, .props)
            triggers.append(CampaignTrigger(id: id, event: event, condition: condition, waitSeconds: wait, whereJSON: whereValue,
                                            count: try triggerCountOf(object["count"]), delaySeconds: delay))
        }
        return triggers
    }

    private static func triggerCountOf(_ json: JSONValue?) throws(CampaignRejection) -> CampaignTriggerCount? {
        guard let json else { return nil }
        guard let object = json.object else { throw .invalid }
        let ops = CampaignTriggerCount.Op.allCases.filter { object[$0.rawValue] != nil }
        guard ops.count == 1, let op = ops.first,
              object.keys.allSatisfy({ $0 == op.rawValue || $0 == "within_days" }),
              let value = object[op.rawValue]?.int, value >= 1 else { throw .invalid }
        var withinDays: Int?
        if let raw = object["within_days"] {
            guard let days = raw.int, (1...RuleCondition.maxCountDays).contains(days) else { throw .invalid }
            withinDays = days
        }
        return CampaignTriggerCount(op: op, value: value, withinDays: withinDays)
    }

    private static func condition(_ json: JSONValue, _ grammar: RuleGrammar) throws(CampaignRejection) -> RuleCondition {
        do {
            return try RuleCondition.parse(json, grammar)
        } catch {
            throw CampaignRejection(rule: error)
        }
    }

    private static func audienceOf(_ json: JSONValue?, registry: CampaignRegistry) throws(CampaignRejection) -> RuleCondition? {
        guard let json else { throw .invalid }
        if json.isNull { return nil }
        return try condition(json, .facts(allowsCounts: true, knowsFact: { registry.fact($0) != nil }))
    }

    private static func limitsOf(_ json: JSONValue?, registry: CampaignRegistry) throws(CampaignRejection) -> CampaignLimits {
        guard let object = json?.object,
              let maxShown = object["max_shown"]?.int, (1...20).contains(maxShown),
              let between = object["min_hours_between"]?.number, between >= 0,
              let dismiss = object["after_dismiss_days"]?.number, dismiss >= 0,
              let action = object["after_action_days"] else { throw .invalid }
        var perVersion: Int?
        if let value = object["max_per_app_version"] {
            guard let count = value.int, (1...20).contains(count) else { throw .invalid }
            perVersion = count
        }
        let afterAction: Double?
        if action.isNull { afterAction = nil } else {
            guard let days = action.number, days >= 0 else { throw .invalid }
            afterAction = days
        }
        let notAfter = try launchEventsOf(object["not_after_in_launch"], registry: registry)
        return CampaignLimits(maxShown: maxShown, maxPerAppVersion: perVersion, minHoursBetween: between, afterDismissDays: dismiss,
                              afterActionDays: afterAction, notAfterInLaunch: notAfter)
    }

    private static func launchEventsOf(_ json: JSONValue?, registry: CampaignRegistry) throws(CampaignRejection) -> [CampaignLaunchEvent] {
        guard let json else { return [] }
        guard let items = json.array, items.count <= 20 else { throw .invalid }
        var events: [CampaignLaunchEvent] = []
        for item in items {
            guard let object = item.object, let event = object["event"]?.string, !event.isEmpty,
                  let whereValue = object["where"] else { throw .invalid }
            let condition = whereValue.isNull ? nil : try Self.condition(whereValue, .props)
            events.append(CampaignLaunchEvent(event: event, condition: condition))
        }
        return events
    }

    private static func showOf(_ json: JSONValue?, registry: CampaignRegistry)
        throws(CampaignRejection) -> (String, [String: JSONValue], String?) {
        guard let object = json?.object, let name = object["placement"]?.string,
              let values = object["values"]?.object else { throw .invalid }
        let textKey = object["text_key"]?.string
        guard let placement = registry.placements[name] else { throw .init(.unknownPlacement) }
        for key in values.keys where placement.fields[key] == nil { throw .init(.unknownValue) }
        for (key, field) in placement.fields {
            guard let value = values[key] else {
                if field.required && !(field.type == .text && textKey != nil) { throw .init(.missingValue) }
                continue
            }
            try check(value, as: field.type, registry: registry)
        }
        return (name, values, textKey)
    }

    private static func check(_ value: JSONValue, as type: CampaignFieldType, registry: CampaignRegistry) throws(CampaignRejection) {
        if CampaignParams.key(value) != nil {
            guard type == .text || type == .string else { throw .init(.typeMismatch) }
            return
        }
        switch type {
        case .text:
            guard let texts = value.object, !texts.isEmpty,
                  texts.values.allSatisfy({ ($0.string ?? "").isEmpty == false }) else { throw .init(.typeMismatch) }
        case .image:
            guard let image = CampaignImage(json: value) else { throw .init(.typeMismatch) }
            if case .asset(let name) = image, !registry.assets.contains(name) { throw .init(.unknownAsset) }
        case .int: guard value.int != nil else { throw .init(.typeMismatch) }
        case .bool: guard value.bool != nil else { throw .init(.typeMismatch) }
        case .string: guard value.string != nil else { throw .init(.typeMismatch) }
        }
    }

    private static func onTapOf(_ json: JSONValue?, registry: CampaignRegistry,
                                targets: [String: CampaignTarget]) throws(CampaignRejection) -> CampaignTap {
        guard let object = json?.object else { throw .invalid }
        if let link = object["link"] {
            guard object.count == 1, let text = link.string, let url = URL(string: text),
                  url.scheme == "https", url.host != nil else { throw .invalid }
            return .link(url)
        }
        guard object.count == 2, let name = object["action"]?.string,
              let rawArgs = object["args"]?.object else { throw .invalid }
        guard let spec = registry.actions[name] else { throw .init(.unknownAction) }
        var args: [String: CampaignValue] = [:]
        for (key, raw) in rawArgs {
            guard let argument = spec[key] else { throw .init(.unknownValue) }
            guard let value = raw.scalar, matches(value, argument.type) else { throw .init(.typeMismatch) }
            args[key] = value
        }
        for (key, argument) in spec where argument.required && args[key] == nil { throw .init(.missingValue) }
        if name == CampaignAction.openStorePageName {
            guard case .string(let target)? = args["target"], targets[target] != nil else { throw .init(.unknownTarget) }
        }
        return .action(name, args)
    }

    private static func matches(_ value: CampaignValue, _ type: CampaignArgumentType) -> Bool {
        switch (value, type) {
        case (.string, .string), (.int, .int), (.int, .number), (.double, .number), (.bool, .bool): true
        default: false
        }
    }
}
