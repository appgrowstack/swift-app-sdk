import Foundation

public struct CampaignCounts: Sendable, Equatable, Codable {
    static let keepDays = 90
    static let maxKeys = 50
    static let dropDays = 30
    static let startGraceMinutes = 10
    static let uncountedPrefix = "campaign"

    var firstSeenAt: Date
    var keys: [Entry]
    var notReadyReported: [String]

    struct Entry: Sendable, Equatable, Codable {
        var event: String
        var whereJSON: JSONValue
        var startedAt: Date
        var lastAt: Date?
        var total: Int
        var days: [String: Int]
        var seenAt: Date

        var key: CampaignCountKey { CampaignCountKey(event: event, whereJSON: whereJSON) }

        enum CodingKeys: String, CodingKey {
            case event, whereJSON = "where", startedAt, lastAt, total, days, seenAt
        }
    }

    init(firstSeenAt: Date, keys: [Entry] = [], notReadyReported: [String] = []) {
        self.firstSeenAt = firstSeenAt
        self.keys = keys
        self.notReadyReported = notReadyReported
    }

    func entry(_ key: CampaignCountKey) -> Entry? {
        keys.first { $0.key == key }
    }

    static func keys(of set: CampaignSet) -> [CampaignCountKey] {
        var out: [CampaignCountKey] = []
        for campaign in set.campaigns {
            let triggerKeys = campaign.triggers.filter { $0.count != nil }.map { CampaignCountKey(event: $0.event, whereJSON: $0.whereJSON) }
            let audienceKeys = (campaign.audience?.countConditions ?? []).map(\.key)
            for key in triggerKeys + audienceKeys where !out.contains(key) { out.append(key) }
        }
        return Array(out.prefix(maxKeys))
    }

    static func updated(_ store: CampaignCounts?, set: CampaignSet, registry: CampaignRegistry, event: CampaignObservedEvent, now: Date,
                        firstSeenAt: Date, timeZone: TimeZone, reported: [String]) -> CampaignCounts? {
        let wanted = keys(of: set)
        guard store != nil || !wanted.isEmpty else { return nil }
        var counts = store ?? CampaignCounts(firstSeenAt: firstSeenAt)
        let startedAt = now.timeIntervalSince(counts.firstSeenAt) <= Double(startGraceMinutes) * 60 ? counts.firstSeenAt : now
        for key in wanted {
            if let index = counts.keys.firstIndex(where: { $0.key == key }) {
                counts.keys[index].seenAt = now
            } else {
                counts.keys.append(Entry(event: key.event, whereJSON: key.whereJSON, startedAt: startedAt, lastAt: nil, total: 0, days: [:],
                                         seenAt: now))
            }
        }
        counts.keys.removeAll { now.timeIntervalSince($0.seenAt) > Double(dropDays) * 86400 }
        let calendar = CampaignCountReader.calendar(timeZone)
        let today = CampaignCountReader.day(now, calendar)
        let oldest = CampaignCountReader.day(calendar.date(byAdding: .day, value: -(keepDays - 1), to: now) ?? now, calendar)
        for index in counts.keys.indices {
            let entry = counts.keys[index]
            if CampaignCountReader.matches(entry.key, where: whereOf(entry.whereJSON, registry: registry), event) {
                counts.keys[index].total += 1
                counts.keys[index].lastAt = now
                counts.keys[index].days[today, default: 0] += 1
            }
            counts.keys[index].days = counts.keys[index].days.filter { $0.key >= oldest }
        }
        for id in reported where !counts.notReadyReported.contains(id) { counts.notReadyReported.append(id) }
        return counts
    }

    private static func whereOf(_ json: JSONValue, registry: CampaignRegistry) -> CampaignCondition? {
        json.isNull ? nil : try? CampaignCondition.parse(json, subject: .prop, registry: registry)
    }
}

struct CampaignCountReader {
    enum Reading: Equatable {
        case notReady
        case value(Int?)
    }

    let store: CampaignCounts?
    let event: CampaignObservedEvent
    let now: Date
    let calendar: Calendar
    let today: String

    init(store: CampaignCounts?, event: CampaignObservedEvent, now: Date, timeZone: TimeZone) {
        self.store = store
        self.event = event
        self.now = now
        calendar = Self.calendar(timeZone)
        today = Self.day(now, calendar)
    }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func day(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func matches(_ key: CampaignCountKey, where condition: CampaignCondition?, _ event: CampaignObservedEvent) -> Bool {
        guard event.name == key.event, !event.name.hasPrefix(CampaignCounts.uncountedPrefix) else { return false }
        guard let condition else { return true }
        return CampaignRules.propsMatch(condition, event.props)
    }

    func reading(_ condition: CampaignCountCondition) -> Reading {
        switch condition.measure {
        case .eventCount: count(condition.key, where: condition.condition, withinDays: condition.withinDays)
        case .daysSinceEvent: daysSince(condition.key, where: condition.condition)
        }
    }

    func trigger(_ trigger: CampaignTrigger, _ count: CampaignTriggerCount) -> Reading {
        self.count(CampaignCountKey(event: trigger.event, whereJSON: trigger.whereJSON), where: trigger.condition, withinDays: count.withinDays)
    }

    private func wholeLife(_ entry: CampaignCounts.Entry) -> Bool {
        guard let store else { return false }
        return entry.startedAt <= store.firstSeenAt
    }

    func count(_ key: CampaignCountKey, where condition: CampaignCondition?, withinDays: Int?) -> Reading {
        guard let entry = store?.entry(key) else { return .notReady }
        let added = Self.matches(key, where: condition, event) ? 1 : 0
        guard let withinDays else { return wholeLife(entry) ? .value(entry.total + added) : .notReady }
        let start = calendar.date(byAdding: .day, value: -(withinDays - 1), to: calendar.startOfDay(for: now)) ?? now
        guard entry.startedAt <= start else { return .notReady }
        var sum = added
        for offset in 0..<withinDays {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            sum += entry.days[Self.day(date, calendar)] ?? 0
        }
        return .value(sum)
    }

    func daysSince(_ key: CampaignCountKey, where condition: CampaignCondition?) -> Reading {
        guard let entry = store?.entry(key) else { return .notReady }
        if Self.matches(key, where: condition, event) { return .value(0) }
        if let last = entry.lastAt {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
            return .value(days)
        }
        return wholeLife(entry) ? .value(nil) : .notReady
    }
}
