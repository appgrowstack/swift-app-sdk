import Foundation

package enum CampaignSetLoader {
    public static let schemaVersion = 1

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
        var campaigns: [Campaign] = []
        var rejections: [Rejection] = []
        var seen: Set<String> = []
        let tagged = items.map { ($0, false) } + screenItems.map { ($0, true) }
        for (item, isScreen) in tagged {
            do throws(CampaignRejection) {
                let campaign = try parseCampaign(item, registry: registry, targets: targets, screens: screens, screen: isScreen)
                guard seen.insert(campaign.id).inserted else { throw CampaignRejection.invalid }
                campaigns.append(campaign)
            } catch {
                rejections.append(Rejection(campaign: rejectedID(item), reason: error.reason))
            }
        }
        return .loaded(CampaignSet(project: project, version: version, policy: policy(root["policy"]),
                                   targets: targets, campaigns: campaigns,
                                   allocations: allocationsOf(root["allocations"], campaigns: campaigns),
                                   releases: releasesOf(root["releases"]), screens: screens,
                                   priceTiers: priceTiersOf(root["pricing"])), rejections: rejections)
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
                    guard let text = ios.string, CampaignVersion(text) != nil else { continue }
                    minHost = text
                }
            }
            let fallback = entry["fallback"]?.string ?? "app"
            guard fallback == "app" || isName(fallback) else { continue }
            let facts = entry["facts"]?.array?.compactMap(\.string) ?? []
            let swipe = entry["dismiss"]?.object?["swipe"]?.bool ?? true
            let script = entry["script_sha256"]?.string.flatMap { text in
                text.count == 44 && text.hasSuffix("=") && Data(base64Encoded: text)?.count == 32 ? text : nil
            }
            screens[id] = CampaignScreen(id: id, sha256: sha, kind: kind, minHost: minHost, fallback: fallback, facts: facts, swipe: swipe,
                                         bytes: entry["bytes"]?.int, scriptSHA256: script)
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
                      let version = row["version"]?.string.flatMap(CampaignVersion.init(appVersion:)),
                      let releasedAt = row["released_at"]?.int,
                      let halted = row["halted"]?.bool else { return nil }
                return CampaignRelease(version: version, releasedAt: Date(timeIntervalSince1970: Double(releasedAt) / 1000),
                                       halted: halted)
            }
        }
        return releases
    }

    private static func allocationsOf(_ json: JSONValue?, campaigns: [Campaign]) -> [String: CampaignAllocation] {
        guard let object = json?.object else { return [:] }
        var allocations: [String: CampaignAllocation] = [:]
        for campaign in campaigns {
            let count = campaign.type == .screen ? (campaign.autoAllocation ? campaign.screenVariants.count : 0)
                : (campaign.variants?.count ?? 0)
            guard count > 0, let entry = object[campaign.id]?.object,
                  let items = entry["weights"]?.array,
                  let policyVersion = entry["policy_version"]?.int, policyVersion >= 0 else { continue }
            let weights = items.compactMap(\.int)
            guard weights.count == items.count, weights.count == count,
                  weights.allSatisfy({ (0...1000).contains($0) }), weights.contains(where: { $0 > 0 }) else { continue }
            allocations[campaign.id] = CampaignAllocation(weights: weights, policyVersion: policyVersion)
        }
        return allocations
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
                                      screens: [String: CampaignScreen], screen: Bool) throws(CampaignRejection) -> Campaign {
        guard let object = json.object else { throw .invalid }
        let isScreenType = object["type"]?.string == CampaignType.screen.rawValue
        guard isScreenType == screen else { throw .invalid }
        if isScreenType {
            return try parseScreenCampaign(object, registry: registry, screens: screens)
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
              let appVersion = ResolvedVersionRange.platforms(object["app_version"]),
              let goals = object["goals"]?.array, !goals.isEmpty,
              let holdout = object["holdout"]?.number, (0...0.5).contains(holdout)
        else { throw .invalid }

        let channels = try channelsOf(object["channels"])
        let startsAt = try timestamp(object, "starts_at")
        let endsAt = try timestamp(object, "ends_at")
        let triggers = try triggersOf(object["triggers"], registry: registry)
        let audience = try audienceOf(object["audience"], registry: registry)
        let limits = try limitsOf(object["limits"], registry: registry)
        let (placement, values, textKey) = try showOf(object["show"], registry: registry)
        let variants = try variantsOf(object["variants"], placement: placement, values: values, textKey: textKey, registry: registry)
        let onTap = try onTapOf(object["on_tap"], registry: registry, targets: targets)

        return Campaign(
            id: id, type: type, title: title, priority: priority, placement: placement, status: status,
            platforms: platforms, appVersion: appVersion, channels: channels,
            startsAt: startsAt, endsAt: endsAt, triggers: triggers, audience: audience, limits: limits,
            holdout: holdout, values: values, textKey: textKey, variants: variants, onTap: onTap,
            placements: [], screenVariants: [], autoAllocation: false
        )
    }

    private static func parseScreenCampaign(_ object: [String: JSONValue], registry: CampaignRegistry,
                                            screens: [String: CampaignScreen]) throws(CampaignRejection) -> Campaign {
        if let schema = object["schema_version"] {
            guard let number = schema.int else { throw .invalid }
            guard number <= schemaVersion else { throw .init(.schemaTooNew) }
        }
        guard let id = object["id"]?.string, isCampaignID(id) || isName(id),
              let status = object["status"]?.string, ["active", "paused", "draft"].contains(status),
              let placementItems = object["placements"]?.array, !placementItems.isEmpty,
              let variantItems = object["variants"]?.array, (1...4).contains(variantItems.count) else { throw .invalid }
        let placements = placementItems.compactMap(\.string)
        guard placements.count == placementItems.count, placements.allSatisfy(isName) else { throw .invalid }
        var variants: [CampaignScreenVariant] = []
        for item in variantItems {
            guard let variant = item.object, let vid = variant["id"]?.string, isName(vid),
                  !variants.contains(where: { $0.id == vid }),
                  let screen = variant["screen"]?.string, isName(screen) else { throw .invalid }
            var weight = 1
            if let raw = variant["weight"] {
                guard let number = raw.int, (0...1000).contains(number) else { throw .invalid }
                weight = number
            }
            guard screens[screen] != nil else { throw .init(.unknownScreen) }
            variants.append(CampaignScreenVariant(id: vid, screen: screen, weight: weight))
        }
        var holdout = 0.0
        if let raw = object["holdout"] {
            guard let number = raw.number, (0...0.5).contains(number) else { throw .invalid }
            holdout = number
        }
        var autoAllocation = false
        if let raw = object["allocation"] {
            guard raw.string == "auto" else { throw .invalid }
            autoAllocation = true
        }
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
        var appVersion: [String: ResolvedVersionRange]?
        if let raw = object["app_version"] {
            guard let ranges = ResolvedVersionRange.platforms(raw) else { throw .invalid }
            appVersion = ranges
        }
        let audience: CampaignCondition?
        if let raw = object["audience"], !raw.isNull {
            audience = try CampaignCondition.parse(raw, subject: .fact, registry: registry, anyFact: true)
        } else {
            audience = nil
        }
        let limits = object["limits"] == nil
            ? CampaignLimits(maxShown: .max, maxPerAppVersion: nil, minHoursBetween: 0, afterDismissDays: 0, afterActionDays: 0,
                             notAfterInLaunch: [])
            : try limitsOf(object["limits"], registry: registry)
        return Campaign(
            id: id, type: .screen, title: object["title"]?.string ?? "", priority: priority, placement: "", status: status,
            platforms: platforms, appVersion: appVersion, channels: try channelsOf(object["channels"]),
            startsAt: object["starts_at"] == nil ? nil : try timestamp(object, "starts_at"),
            endsAt: object["ends_at"] == nil ? nil : try timestamp(object, "ends_at"),
            triggers: [], audience: audience, limits: limits, holdout: holdout, values: [:], textKey: nil, variants: nil,
            onTap: .none, placements: placements, screenVariants: variants, autoAllocation: autoAllocation
        )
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
            let condition = whereValue.isNull
                ? nil : try CampaignCondition.parse(whereValue, subject: .prop, registry: registry)
            triggers.append(CampaignTrigger(id: id, event: event, condition: condition, waitSeconds: wait))
        }
        return triggers
    }

    private static func audienceOf(_ json: JSONValue?, registry: CampaignRegistry) throws(CampaignRejection) -> CampaignCondition? {
        guard let json else { throw .invalid }
        if json.isNull { return nil }
        return try CampaignCondition.parse(json, subject: .fact, registry: registry)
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
            let condition = whereValue.isNull
                ? nil : try CampaignCondition.parse(whereValue, subject: .prop, registry: registry)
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

    private static func variantsOf(_ json: JSONValue?, placement: String, values: [String: JSONValue], textKey: String?,
                                   registry: CampaignRegistry) throws(CampaignRejection) -> [CampaignVariant]? {
        guard let json else { return nil }
        guard let items = json.array, items.count == 2 else { throw .invalid }
        var ids: Set<String> = []
        var variants: [CampaignVariant] = []
        for item in items {
            guard let object = item.object, let id = object["id"]?.string, isName(id),
                  id != "holdout", id != "treatment", !ids.contains(id),
                  let own = object["values"]?.object else { throw .invalid }
            var ownTextKey: String?
            if let raw = object["text_key"] {
                guard let text = raw.string else { throw .invalid }
                ownTextKey = text
            }
            ids.insert(id)
            var show: [String: JSONValue] = [
                "placement": .string(placement), "values": .object(values.merging(own) { $1 }),
            ]
            if let key = ownTextKey ?? textKey { show["text_key"] = .string(key) }
            _ = try showOf(.object(show), registry: registry)
            variants.append(CampaignVariant(id: id, values: own, textKey: ownTextKey))
        }
        return variants
    }

    private static func check(_ value: JSONValue, as type: CampaignFieldType, registry: CampaignRegistry) throws(CampaignRejection) {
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
