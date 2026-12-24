import AppGrowStackCore
import CampaignCore
import DebugCore
import Foundation
import PurchasesCore
import RulesCore

extension AppGrowStackDebug {
    static let sdk = "swift-app-sdk/\(AppGrowStackSDK.version)"

    private func time(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public func board(_ id: String) async -> [DebugRow] {
        switch id {
        case DebugItemID.boardState: stateRows()
        case DebugItemID.boardEntitlement: entitlementRows()
        case DebugItemID.boardSet: setRows()
        case DebugItemID.boardCampaigns: campaignRows()
        case DebugItemID.boardTraces: records.traces.recent.map(traceRow)
        case DebugItemID.boardExplain: await explainRows()
        case DebugItemID.boardEvents: eventRows()
        case DebugItemID.boardSessions: sessionRows()
        case DebugItemID.boardOffers: await offerRows()
        default: []
        }
    }

    private func stateRows() -> [DebugRow] {
        let person = stack.person()
        return [
            DebugRow("sdk", Self.sdk),
            DebugRow("app", "\(stack.app.version) (\(stack.app.build))"),
            DebugRow("environment", stack.app.environment.header),
            DebugRow("install_id", stack.installID),
            DebugRow("person_id", person == stack.installID ? "—" : person),
            DebugRow("device", stack.deviceHash),
            DebugRow("marks", marks.sorted().joined(separator: ", ").ifEmpty("—")),
            DebugRow("segments", stack.segments.sorted().joined(separator: ", ").ifEmpty("—")),
            DebugRow("price_tier", stack.priceTier ?? "—"),
            DebugRow("clock_offset_s", String(stack.clock.offset)),
            DebugRow("server", stack.server.baseURL.absoluteString),
            DebugRow("internal_device", isInternalDevice ? "true" : "false"),
        ]
    }

    private func entitlementRows() -> [DebugRow] {
        guard let entitlements = purchases?.entitlements else { return [DebugRow("entitlement", "—")] }
        let answer = entitlements.current
        var rows = [
            DebugRow("source", answer.source.rawValue.uppercased()),
            DebugRow("is_premium", answer.isPremium ? "true" : "false"),
            DebugRow("state", answer.state.rawValue),
            DebugRow("product_id", answer.productID ?? "—"),
            DebugRow("plan", answer.plan?.rawValue ?? "—"),
            DebugRow("expires_at", time(answer.expiresAt)),
            DebugRow("will_renew", answer.willRenew.map { $0 ? "true" : "false" } ?? "—"),
            DebugRow("checked_at", time(answer.checkedAt)),
            DebugRow("cache_read_at", time(entitlements.cachedAt)),
            DebugRow("store_only", entitlements.storeAnswer.map { "\($0.productID) \(time($0.expiresAt))" } ?? "—"),
        ]
        if let grant = answer.grant {
            rows += [
                DebugRow("grant.kind", grant.kind.rawValue), DebugRow("grant.reason", grant.reason),
                DebugRow("grant.until", time(grant.until)), DebugRow("grant.by", grant.by ?? "—"),
            ]
        }
        return rows
    }

    private func setRows() -> [DebugRow] {
        var rows: [DebugRow] = []
        if let loaded = campaignEngine?.loadedSet {
            rows += [
                DebugRow("campaigns.version", String(loaded.version)), DebugRow("campaigns.result", loaded.result),
                DebugRow("campaigns.fetched_at", time(loaded.fetchedAt)), DebugRow("campaigns.etag", loaded.etag ?? "—"),
            ]
        } else {
            rows.append(DebugRow("campaigns.version", campaignEngine?.set.map { String($0.version) } ?? "—"))
        }
        rows.append(DebugRow("publication", stack.app.environment.value.rawValue))
        if let config { rows.append(DebugRow("config.version", String(config.session.setVersion))) }
        return rows
    }

    private func campaignRows() -> [DebugRow] {
        campaigns().map { DebugRow($0.id, "\($0.type) · \($0.status) · \($0.placement)") }
    }

    private func traceRow(_ trace: JSONValue) -> DebugRow {
        guard case .object(let object) = trace else { return DebugRow("trace", trace.prettyText) }
        let campaign: String = if case .string(let id)? = object["campaign"] { id } else { "—" }
        let outcome: String = if case .string(let value)? = object["outcome"] { value } else { "—" }
        return DebugRow(campaign, outcome)
    }

    private func explainRows() async -> [DebugRow] {
        var rows: [DebugRow] = []
        for placement in await placements() {
            rows += await explain(placement: placement).map { DebugRow("\(placement) · \($0.label)", $0.value) }
        }
        return rows
    }

    private func eventRows() -> [DebugRow] {
        records.events.recent.map { event in
            let props = event.props.sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.short($0.value))" }.joined(separator: " ")
            return DebugRow((event.debug ? "● " : "") + event.name, [time(event.at), props].filter { !$0.isEmpty }.joined(separator: " "))
        }
    }

    private static func short(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): text
        case .int(let count): String(count)
        case .double(let number): String(number)
        case .bool(let flag): flag ? "true" : "false"
        default: value.prettyText
        }
    }

    private func sessionRows() -> [DebugRow] {
        guard let sessions else { return [] }
        return [
            DebugRow("session_id", sessions.currentSessionID ?? "—"),
            DebugRow("screen", sessions.currentScreen ?? "—"),
        ]
    }

    private func offerRows() async -> [DebugRow] {
        await (offers?.debugOfferWindows() ?? []).map {
            DebugRow($0.id, "\($0.state.rawValue) · \(time($0.startedAt)) → \(time($0.endsAt)) · \($0.synced ? "synced" : "local")")
        }
    }

    public func export(overrides: DebugOverrides, readsOverrides: Bool) async -> DebugExport {
        let person = stack.person()
        let entitlement = purchases?.entitlements.current
        let set = campaignEngine?.loadedSet.flatMap { loaded -> DebugExportSet? in
            let source: DebugExportSet.Source? = switch loaded.result {
            case "fetched": .network
            case "not_modified": .notModified
            case "cached": .cache
            default: nil
            }
            return source.map { DebugExportSet(version: loaded.version, source: $0, fetchedAt: loaded.fetchedAt, publication: stack.app.environment.value) }
        }
        return DebugExport(
            exportedAt: stack.clock.deviceNow(), sdk: Self.sdk, environment: stack.app.environment, appVersion: stack.app.version,
            build: stack.app.build, installID: stack.installID, personID: person == stack.installID ? nil : person, device: stack.deviceHash,
            marks: marks.sorted(), segments: stack.segments.sorted(), priceTier: stack.priceTier,
            entitlement: entitlement.map(Self.exported) ?? .none, set: set, overrides: overrides, readsOverrides: readsOverrides,
            offers: await offers?.debugOfferWindows() ?? [], traces: [], events: [])
    }

    static func exported(_ answer: Entitlement) -> DebugExportEntitlement {
        DebugExportEntitlement(
            isPremium: answer.isPremium, state: answer.state.rawValue, source: answer.source.rawValue, productID: answer.productID,
            plan: answer.plan?.rawValue, expiresAt: answer.expiresAt, willRenew: answer.willRenew, checkedAt: answer.checkedAt,
            grant: answer.grant.map { .init(kind: $0.kind.rawValue, reason: $0.reason, until: $0.until, by: $0.by) })
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
