import Foundation
import Observation

@MainActor
@Observable
public final class AppNotices {
    public static let refreshInterval: TimeInterval = 15 * 60

    public private(set) var notices: [Notice]
    public private(set) var unreadCount: Int
    public private(set) var presented: Notice?
    public private(set) var isRefreshing = false
    public private(set) var lastError: String?

    public private(set) var card: Notice?
    @ObservationIgnored private var cardHandled: Set<String> = []
    @ObservationIgnored private var shownThisLaunch: Set<String> = []
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private let source: any NoticeSource
    @ObservationIgnored private let store: any NoticeStore
    @ObservationIgnored private let events: (any NoticeEvents)?
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(source: any NoticeSource, store: any NoticeStore = UserDefaultsNoticeStore(), events: (any NoticeEvents)? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.source = source
        self.store = store
        self.events = events
        self.now = now
        let saved = store.saved
        let current = (saved?.feed.notices ?? []).filter { $0.endsAt > now() }
        notices = current
        unreadCount = current.filter { !$0.read }.count
        fetchedAt = saved?.fetchedAt
    }

    public func notice(_ id: String) -> Notice? { notices.first { $0.id == id } }

    public func refresh(force: Bool = false) async {
        if !force, let fetchedAt, now().timeIntervalSince(fetchedAt) < Self.refreshInterval, now() >= fetchedAt { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let feed = try await source.feed()
            apply(feed)
            lastError = nil
        } catch {
            lastError = String(describing: error)
        }
    }

    public func markRead(_ ids: [String]) async {
        let unread = Set(ids).intersection(notices.filter { !$0.read }.map(\.id))
        guard !unread.isEmpty else { return }
        notices = notices.map { n in
            var n = n
            if unread.contains(n.id) { n.read = true }
            return n
        }
        unreadCount = notices.filter { !$0.read }.count
        save()
        do {
            let remaining = try await source.markRead(Array(unread).sorted())
            unreadCount = min(remaining, notices.filter { !$0.read }.count)
            save()
        } catch {
            lastError = String(describing: error)
            fetchedAt = nil
        }
    }

    public func markAllRead() async {
        await markRead(notices.filter { !$0.read }.map(\.id))
    }

    public func open(_ id: String, from: NoticeOpenSource = .push) async {
        if notice(id) == nil { await refresh(force: true) }
        guard let found = notice(id) else { return }
        presented = found
        events?.record(.opened(notice: found.id, kind: found.kind, from: from))
        await markRead([found.id])
        presented = notice(id) ?? found
    }

    public func closeDetail() {
        presented = nil
    }

    public func shown(_ notice: Notice, surface: NoticeSurface = .list) {
        let key = "\(surface.rawValue):\(notice.id)"
        guard !shownThisLaunch.contains(key) else { return }
        shownThisLaunch.insert(key)
        events?.record(.shown(notice: notice.id, kind: notice.kind, surface: surface))
    }

    public func linkTapped(_ notice: Notice) {
        guard let link = notice.link else { return }
        events?.record(.linkTapped(notice: notice.id, kind: notice.kind, link: link.kindName))
    }

    public func cardShown() async {
        guard let card else { return }
        shown(card, surface: .card)
        await markRead([card.id])
    }

    public func cardDismissed() async {
        guard let card else { return }
        cardHandled.insert(card.id)
        self.card = nil
        await markRead([card.id])
    }

    func apply(_ feed: NoticeFeed) {
        let at = now()
        notices = feed.notices.filter { $0.endsAt > at }.sorted { $0.publishedAt > $1.publishedAt }
        unreadCount = min(feed.unread, notices.filter { !$0.read }.count)
        if card == nil, let id = feed.card, !cardHandled.contains(id) {
            card = notices.first { $0.id == id && !$0.read && $0.importance == .important }
        }
        fetchedAt = at
        save()
    }

    private func save() {
        store.saved = SavedNoticeFeed(feed: NoticeFeed(notices: notices, unread: unreadCount, card: nil), fetchedAt: fetchedAt ?? now())
    }
}
