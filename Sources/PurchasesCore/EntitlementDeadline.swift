import Foundation

enum EntitlementDeadline {
    static let settle: TimeInterval = 30
    static let longestWait: TimeInterval = EntitlementRules.cacheFreshFor

    static func next(after answer: Entitlement, record: EntitlementRecord, store: StoreEntitlement?, grace: TimeInterval, now: Date) -> Date? {
        guard answer.isPremium, answer.source != .override else { return nil }
        let server = record.cache.map(\.entitlement).flatMap { $0.active ? $0 : nil }
        let serverEnd = server.flatMap { $0.state == .grace ? $0.graceUntil ?? $0.expiresAt : $0.expiresAt }
        let appEnd = answer.source == .grant && answer.grant?.kind == .app ? answer.expiresAt : nil
        let lateStoreEnd = answer.source == .local && answer.state == .grace ? record.lastStore?.end : nil
        let ended = record.cache.map(\.entitlement).flatMap { $0.active || $0.productID != answer.productID ? nil : $0.expiresAt }
        let staleStoreEnd = answer.source == .local && answer.expiresAt == nil && answer.productID != nil ? ended : nil
        let ends = [serverEnd, store?.end, appEnd, lateStoreEnd, staleStoreEnd].compactMap(\.self)
        let changes = [
            server?.graceUntil, store?.expiresAt, record.app?.grant?.until,
            (server?.graceUntil ?? server?.expiresAt)?.addingTimeInterval(grace), record.lastStore?.end?.addingTimeInterval(grace),
        ].compactMap(\.self)
        let coming = (ends + changes).filter { $0 > now }.min()
        guard !ends.contains(where: { $0 > now }), let passed = ends.max() else { return coming }
        let settled = passed.addingTimeInterval(settle)
        let again = now < settled ? settled : now.addingTimeInterval(EntitlementRules.cacheFreshFor)
        return coming.map { min($0, again) } ?? again
    }

    static func awaitedRenewal(from previous: Entitlement, to next: Entitlement, now: Date) -> Date? {
        guard previous.isPremium, !next.isPremium, previous.state == .active, previous.source == .store || previous.source == .local,
              previous.plan?.needsKnownEnd != true, previous.willRenew != false, mayRenew(next), let end = previous.expiresAt, end <= now else { return nil }
        return end
    }

    static func mayRenew(_ ended: Entitlement) -> Bool {
        ended.source != .override && ended.state != .revoked && ended.willRenew != false
    }
}
