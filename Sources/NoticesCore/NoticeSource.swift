import Foundation

public protocol NoticeSource: Sendable {
    func feed() async throws -> NoticeFeed
    func markRead(_ ids: [String]) async throws -> Int
}

public struct SavedNoticeFeed: Sendable, Hashable, Codable {
    public var feed: NoticeFeed
    public var fetchedAt: Date

    public init(feed: NoticeFeed, fetchedAt: Date) {
        self.feed = feed
        self.fetchedAt = fetchedAt
    }
}

public protocol NoticeStore: Sendable {
    var saved: SavedNoticeFeed? { get nonmutating set }
}

public struct UserDefaultsNoticeStore: NoticeStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "notices.feed") {
        self.defaults = defaults
        self.key = key
    }

    public var saved: SavedNoticeFeed? {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SavedNoticeFeed.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
}

public final class MemoryNoticeStore: NoticeStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SavedNoticeFeed?

    public init(saved: SavedNoticeFeed? = nil) { stored = saved }

    public var saved: SavedNoticeFeed? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

public struct StaticNoticeSource: NoticeSource {
    public let notices: [Notice]

    public init(_ notices: [Notice]) { self.notices = notices }

    public func feed() async throws -> NoticeFeed { NoticeFeed(notices: notices) }

    public func markRead(_ ids: [String]) async throws -> Int {
        notices.filter { !$0.read && !ids.contains($0.id) }.count
    }
}
