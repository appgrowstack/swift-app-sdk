import Foundation

public enum NoticeKind: String, Sendable, Hashable, Codable, CaseIterable {
    case announcement
    case feature
    case maintenance
    case supportReply = "support_reply"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = NoticeKind(rawValue: raw) ?? .announcement
    }
}

public enum NoticeImportance: String, Sendable, Hashable, Codable {
    case normal
    case important

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = NoticeImportance(rawValue: raw) ?? .normal
    }
}

public struct NoticeImage: Sendable, Hashable, Codable {
    public let url: URL
    public let width: Int
    public let height: Int
    public let alt: String?

    public init(url: URL, width: Int, height: Int, alt: String? = nil) {
        self.url = url
        self.width = width
        self.height = height
        self.alt = alt
    }

    public var aspectRatio: Double { height > 0 ? Double(width) / Double(height) : 16.0 / 9.0 }
}

public enum NoticeLink: Sendable, Hashable, Codable {
    case route(String, label: String?)
    case url(URL, label: String?)

    public var label: String? {
        switch self {
        case .route(_, let label), .url(_, let label): label
        }
    }

    public var kindName: String {
        switch self {
        case .route: "route"
        case .url: "url"
        }
    }

    private enum Keys: String, CodingKey { case kind, route, url, label }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let label = try c.decodeIfPresent(String.self, forKey: .label)
        switch try c.decode(String.self, forKey: .kind) {
        case "route": self = .route(try c.decode(String.self, forKey: .route), label: label)
        case "url": self = .url(try c.decode(URL.self, forKey: .url), label: label)
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown link kind")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(kindName, forKey: .kind)
        try c.encodeIfPresent(label, forKey: .label)
        switch self {
        case .route(let route, _): try c.encode(route, forKey: .route)
        case .url(let url, _): try c.encode(url, forKey: .url)
        }
    }
}

public struct Notice: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: NoticeKind
    public let importance: NoticeImportance
    public let title: String
    public let body: String
    public let image: NoticeImage?
    public let link: NoticeLink?
    public let publishedAt: Date
    public let endsAt: Date
    public var read: Bool

    public init(id: String, kind: NoticeKind, importance: NoticeImportance = .normal, title: String, body: String,
                image: NoticeImage? = nil, link: NoticeLink? = nil, publishedAt: Date, endsAt: Date, read: Bool = false) {
        self.id = id
        self.kind = kind
        self.importance = importance
        self.title = title
        self.body = body
        self.image = image
        self.link = link
        self.publishedAt = publishedAt
        self.endsAt = endsAt
        self.read = read
    }

    private enum Keys: String, CodingKey {
        case id, kind, importance, title, body, image, link, read
        case publishedAt = "published_at"
        case endsAt = "ends_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(NoticeKind.self, forKey: .kind)
        importance = try c.decodeIfPresent(NoticeImportance.self, forKey: .importance) ?? .normal
        title = try c.decode(String.self, forKey: .title)
        body = try c.decode(String.self, forKey: .body)
        image = try c.decodeIfPresent(NoticeImage.self, forKey: .image)
        link = try c.decodeIfPresent(NoticeLink.self, forKey: .link)
        publishedAt = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .publishedAt) / 1000)
        endsAt = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .endsAt) / 1000)
        read = try c.decodeIfPresent(Bool.self, forKey: .read) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(importance, forKey: .importance)
        try c.encode(title, forKey: .title)
        try c.encode(body, forKey: .body)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encodeIfPresent(link, forKey: .link)
        try c.encode((publishedAt.timeIntervalSince1970 * 1000).rounded(), forKey: .publishedAt)
        try c.encode((endsAt.timeIntervalSince1970 * 1000).rounded(), forKey: .endsAt)
        try c.encode(read, forKey: .read)
    }
}

public struct NoticeFeed: Sendable, Hashable, Codable {
    public var notices: [Notice]
    public var unread: Int
    public var card: String?

    public init(notices: [Notice] = [], unread: Int? = nil, card: String? = nil) {
        self.notices = notices
        self.unread = unread ?? notices.filter { !$0.read }.count
        self.card = card
    }

    public static let empty = NoticeFeed()

    public static func decode(_ data: Data) throws -> NoticeFeed {
        try JSONDecoder().decode(NoticeFeed.self, from: data)
    }
}

public enum NoticeRoute {
    public static let prefix = "notices/"

    public static func noticeID(fromRoute route: String) -> String? {
        guard route.hasPrefix(prefix) else { return nil }
        let id = String(route.dropFirst(prefix.count))
        return id.isEmpty || id.contains("/") ? nil : id
    }
}
