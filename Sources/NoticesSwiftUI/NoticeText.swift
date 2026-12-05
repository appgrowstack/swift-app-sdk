import Foundation
import NoticesCore

public enum NoticeText {
    public static var title: String { String(localized: "notices.title", bundle: .module) }
    public static var empty: String { String(localized: "notices.empty", bundle: .module) }
    public static var markAllRead: String { String(localized: "notices.mark_all_read", bundle: .module) }
    public static var close: String { String(localized: "notices.close", bundle: .module) }
    public static var openLink: String { String(localized: "notices.open_link", bundle: .module) }
    public static var bell: String { String(localized: "notices.bell", bundle: .module) }
    public static var markAllReadQuestion: String { String(localized: "notices.mark_all_read_question", bundle: .module) }
    public static var markAllReadConfirm: String { String(localized: "notices.mark_all_read_confirm", bundle: .module) }
    public static var cancel: String { String(localized: "notices.cancel", bundle: .module) }
    public static var see: String { String(localized: "notices.see", bundle: .module) }
    public static var ok: String { String(localized: "notices.ok", bundle: .module) }
    public static var yesterday: String { String(localized: "notices.yesterday", bundle: .module) }

    public static func unread(_ count: Int) -> String {
        String(format: String(localized: "notices.unread", bundle: .module), count)
    }

    public static func kind(_ kind: NoticeKind) -> String {
        switch kind {
        case .announcement: String(localized: "notices.kind.announcement", bundle: .module)
        case .feature: String(localized: "notices.kind.feature", bundle: .module)
        case .maintenance: String(localized: "notices.kind.maintenance", bundle: .module)
        case .supportReply: String(localized: "notices.kind.support_reply", bundle: .module)
        }
    }

    public static func badge(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    public static func date(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        }
        let startOfToday = calendar.startOfDay(for: now)
        let startOfDate = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startOfDate, to: startOfToday).day ?? 0
        if days == 1 { return yesterday }
        if days > 1 && days < 7 {
            return date.formatted(Date.FormatStyle().weekday(.wide).locale(locale))
        }
        let md = date.formatted(Date.FormatStyle().month(.defaultDigits).day().locale(locale))
        let weekday = date.formatted(Date.FormatStyle().weekday(.abbreviated).locale(locale))
        return "\(md)(\(weekday))"
    }

    public static func excerpt(_ body: String) -> String {
        let plain = String(markdown(body).characters)
        let line = plain.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.trimmingCharacters(in: .whitespaces)
    }

    public static func symbol(_ kind: NoticeKind) -> String {
        switch kind {
        case .announcement: "megaphone.fill"
        case .feature: "sparkles"
        case .maintenance: "wrench.and.screwdriver.fill"
        case .supportReply: "bubble.left.and.bubble.right.fill"
        }
    }

    public static func markdown(_ body: String) -> AttributedString {
        (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body)
    }
}
