import Foundation
import NoticesCore
import Testing

final class FakeNoticeSource: NoticeSource, @unchecked Sendable {
    private let lock = NSLock()
    var answer: NoticeFeed
    var failsRead = false
    private(set) var feeds = 0
    private(set) var reads: [[String]] = []

    init(_ answer: NoticeFeed) { self.answer = answer }

    func feed() async throws -> NoticeFeed {
        lock.withLock {
            feeds += 1
            return answer
        }
    }

    func markRead(_ ids: [String]) async throws -> Int {
        try lock.withLock {
            reads.append(ids)
            if failsRead { throw URLError(.notConnectedToInternet) }
            return answer.notices.filter { !$0.read && !reads.joined().contains($0.id) }.count
        }
    }
}

final class Recorder: NoticeEvents, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var events: [NoticeEvent] = []
    func record(_ event: NoticeEvent) { lock.withLock { events.append(event) } }
}

final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_765_000_000)
}

func notice(_ id: String, importance: NoticeImportance = .normal, read: Bool = false, ago: TimeInterval = 3600, kind: NoticeKind = .feature) -> Notice {
    let base = Date(timeIntervalSince1970: 1_765_000_000)
    return Notice(id: id, kind: kind, importance: importance, title: "タイトル \(id)", body: "本文", publishedAt: base.addingTimeInterval(-ago),
                  endsAt: base.addingTimeInterval(86_400 * 30), read: read)
}

let fixed: @Sendable () -> Date = { Date(timeIntervalSince1970: 1_765_000_000) }

@MainActor
struct AppNoticesTests {
    @Test func refreshLoadsNewestFirstAndCountsUnread() async {
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("a", ago: 7200), notice("b", read: true, ago: 60)], unread: 1))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), now: fixed)
        await notices.refresh()
        #expect(notices.notices.map(\.id) == ["b", "a"])
        #expect(notices.unreadCount == 1)
    }

    @Test func refreshWaitsFifteenMinutesUnlessForced() async {
        let clock = Clock()
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("a")]))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), now: { clock.now })
        await notices.refresh()
        clock.now = clock.now.addingTimeInterval(600)
        await notices.refresh()
        #expect(source.feeds == 1)
        clock.now = clock.now.addingTimeInterval(301)
        await notices.refresh()
        #expect(source.feeds == 2)
        await notices.refresh(force: true)
        #expect(source.feeds == 3)
    }

    @Test func savedFeedShowsTheBadgeBeforeTheNetwork() async {
        let store = MemoryNoticeStore()
        let first = AppNotices(source: FakeNoticeSource(NoticeFeed(notices: [notice("a"), notice("b")])), store: store, now: fixed)
        await first.refresh()
        let offline = AppNotices(source: FakeNoticeSource(.empty), store: store, now: fixed)
        #expect(offline.unreadCount == 2)
        #expect(offline.card == nil)
    }

    @Test func markReadChangesTheScreenFirstAndSendsOnlyUnread() async {
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("a"), notice("b"), notice("c", read: true)]))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), now: fixed)
        await notices.refresh()
        await notices.markRead(["a", "c"])
        #expect(source.reads == [["a"]])
        #expect(notices.unreadCount == 1)
        #expect(notices.notice("a")?.read == true)
        await notices.markAllRead()
        #expect(source.reads.last == ["b"])
        #expect(notices.unreadCount == 0)
    }

    @Test func failedReadKeepsTheScreenAndRefreshesNextTime() async {
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("a")]))
        source.failsRead = true
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), now: fixed)
        await notices.refresh()
        await notices.markRead(["a"])
        #expect(notices.unreadCount == 0)
        #expect(notices.lastError != nil)
        await notices.refresh()
        #expect(source.feeds == 2)
    }

    @Test func openFromPushFetchesWhenUnknownAndRecords() async {
        let recorder = Recorder()
        let source = FakeNoticeSource(NoticeFeed(notices: []))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), events: recorder, now: fixed)
        await notices.refresh()
        source.answer = NoticeFeed(notices: [notice("late")])
        await notices.open("late")
        #expect(notices.presented?.id == "late")
        #expect(notices.presented?.read == true)
        #expect(recorder.events == [.opened(notice: "late", kind: .feature, from: .push)])
        notices.closeDetail()
        #expect(notices.presented == nil)
    }

    @Test func cardIsTheServersImportantUnreadAndStaysUntilDismissed() async {
        let recorder = Recorder()
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("big", importance: .important), notice("small")], card: "big"))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), events: recorder, now: fixed)
        await notices.refresh()
        #expect(notices.card?.id == "big")
        await notices.cardShown()
        #expect(notices.card?.id == "big")
        #expect(notices.notice("big")?.read == true)
        await notices.cardDismissed()
        #expect(notices.card == nil)
        await notices.refresh(force: true)
        #expect(notices.card == nil)
        #expect(recorder.events == [.shown(notice: "big", kind: .feature, surface: .card)])
    }

    @Test func cardIgnoresNormalOrReadNotices() async {
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("n"), notice("r", importance: .important, read: true)], card: "n"))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), now: fixed)
        await notices.refresh()
        #expect(notices.card == nil)
        source.answer = NoticeFeed(notices: [notice("r", importance: .important, read: true)], card: "r")
        await notices.refresh(force: true)
        #expect(notices.card == nil)
    }

    @Test func shownIsRecordedOncePerLaunchAndSurface() async {
        let recorder = Recorder()
        let notices = AppNotices(source: FakeNoticeSource(.empty), store: MemoryNoticeStore(), events: recorder, now: fixed)
        let a = notice("a")
        notices.shown(a)
        notices.shown(a)
        notices.shown(a, surface: .card)
        #expect(recorder.events.count == 2)
    }

    @Test func endedNoticesAreDropped() async {
        let clock = Clock()
        let source = FakeNoticeSource(NoticeFeed(notices: [notice("a")]))
        let notices = AppNotices(source: source, store: MemoryNoticeStore(), now: { clock.now })
        clock.now = clock.now.addingTimeInterval(86_400 * 31)
        await notices.refresh()
        #expect(notices.notices.isEmpty)
    }
}

struct NoticeDecodingTests {
    @Test func decodesTheDeviceAnswer() throws {
        let json = #"""
        {"notices":[{"id":"auto_week_3_4","kind":"feature","importance":"important","title":"t","body":"**b**",
        "image":{"url":"https://api.appgrowstack.com/v1/notices/images/pk_x/ab","width":1200,"height":800,"alt":"a"},
        "link":{"kind":"route","route":"weekly_summary","label":"見る"},"published_at":1765000000000,"ends_at":1767600000000,"read":false},
        {"id":"sr_msg_1","kind":"support_reply","importance":"normal","title":"t","body":"b","image":null,
        "link":{"kind":"url","url":"https://example.com/x","label":null},"published_at":1765000000000,"ends_at":1767600000000,"read":true},
        {"id":"x","kind":"someday","importance":"loud","title":"t","body":"b","image":null,"link":null,"published_at":1,"ends_at":2,"read":false}],
        "unread":2,"card":"auto_week_3_4"}
        """#
        let feed = try NoticeFeed.decode(Data(json.utf8))
        #expect(feed.unread == 2)
        #expect(feed.card == "auto_week_3_4")
        #expect(feed.notices[0].link == .route("weekly_summary", label: "見る"))
        #expect(feed.notices[0].image?.aspectRatio == 1.5)
        #expect(feed.notices[0].publishedAt == Date(timeIntervalSince1970: 1_765_000_000))
        #expect(feed.notices[1].kind == .supportReply)
        #expect(feed.notices[1].link == .url(URL(string: "https://example.com/x")!, label: nil))
        #expect(feed.notices[2].kind == .announcement)
        #expect(feed.notices[2].importance == .normal)
        let again = try JSONDecoder().decode(NoticeFeed.self, from: JSONEncoder().encode(feed))
        #expect(again == feed)
    }

    @Test func routeOfAPushNamesTheNotice() {
        #expect(NoticeRoute.noticeID(fromRoute: "notices/auto_week") == "auto_week")
        #expect(NoticeRoute.noticeID(fromRoute: "notices/") == nil)
        #expect(NoticeRoute.noticeID(fromRoute: "support") == nil)
        #expect(NoticeRoute.noticeID(fromRoute: "notices/a/b") == nil)
    }

    @Test func eventsCarryTheCatalogNames() {
        #expect(NoticeEvent.shown(notice: "a", kind: .feature, surface: .list).name == "notice_shown")
        #expect(NoticeEvent.opened(notice: "a", kind: .maintenance, from: .push).props == ["notice": "a", "kind": "maintenance", "from": "push"])
        #expect(NoticeEvent.linkTapped(notice: "a", kind: .supportReply, link: "route").props["kind"] == "support_reply")
    }
}
