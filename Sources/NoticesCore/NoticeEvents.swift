public enum NoticeSurface: String, Sendable, Hashable {
    case list
    case card
}

public enum NoticeOpenSource: String, Sendable, Hashable {
    case list
    case card
    case push
}

public enum NoticeEvent: Sendable, Hashable {
    case shown(notice: String, kind: NoticeKind, surface: NoticeSurface)
    case opened(notice: String, kind: NoticeKind, from: NoticeOpenSource)
    case linkTapped(notice: String, kind: NoticeKind, link: String)

    public var name: String {
        switch self {
        case .shown: "notice_shown"
        case .opened: "notice_opened"
        case .linkTapped: "notice_link_tapped"
        }
    }

    public var props: [String: String] {
        switch self {
        case let .shown(notice, kind, surface): ["notice": notice, "kind": kind.rawValue, "surface": surface.rawValue]
        case let .opened(notice, kind, from): ["notice": notice, "kind": kind.rawValue, "from": from.rawValue]
        case let .linkTapped(notice, kind, link): ["notice": notice, "kind": kind.rawValue, "link": link]
        }
    }
}

public protocol NoticeEvents: Sendable {
    func record(_ event: NoticeEvent)
}

public struct NoticeEventsClosure: NoticeEvents {
    private let body: @Sendable (NoticeEvent) -> Void

    public init(_ body: @escaping @Sendable (NoticeEvent) -> Void) { self.body = body }

    public func record(_ event: NoticeEvent) { body(event) }
}
