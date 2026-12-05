import NoticesCore
import SwiftUI

public struct NoticeTheme: Sendable {
    public var accent: Color
    public var badge: Color
    public var badgeText: Color
    public var background: Color
    public var surface: Color
    public var primaryText: Color
    public var secondaryText: Color
    public var unreadDot: Color
    public var cornerRadius: CGFloat
    public var titleFont: Font
    public var bodyFont: Font
    public var captionFont: Font
    public var kindColors: [NoticeKind: Color]

    public init(
        accent: Color = .accentColor,
        badge: Color = .red,
        badgeText: Color = .white,
        background: Color = Color.noticeSystemBackground,
        surface: Color = Color.noticeSecondaryBackground,
        primaryText: Color = .primary,
        secondaryText: Color = .secondary,
        unreadDot: Color? = nil,
        cornerRadius: CGFloat = 12,
        titleFont: Font = .headline,
        bodyFont: Font = .body,
        captionFont: Font = .caption,
        kindColors: [NoticeKind: Color] = [:]
    ) {
        self.accent = accent
        self.badge = badge
        self.badgeText = badgeText
        self.background = background
        self.surface = surface
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.unreadDot = unreadDot ?? accent
        self.cornerRadius = cornerRadius
        self.titleFont = titleFont
        self.bodyFont = bodyFont
        self.captionFont = captionFont
        self.kindColors = kindColors
    }

    public static let standard = NoticeTheme()

    public func color(for kind: NoticeKind) -> Color {
        if let c = kindColors[kind] { return c }
        switch kind {
        case .announcement: return .blue
        case .feature: return accent
        case .maintenance: return .orange
        case .supportReply: return .green
        }
    }
}

extension Color {
    public static var noticeSystemBackground: Color {
        #if canImport(UIKit) && !os(watchOS)
        Color(uiColor: .systemBackground)
        #else
        Color.clear
        #endif
    }

    public static var noticeSecondaryBackground: Color {
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        Color(uiColor: .secondarySystemBackground)
        #else
        Color.gray.opacity(0.12)
        #endif
    }
}

private struct NoticeThemeKey: EnvironmentKey {
    static let defaultValue = NoticeTheme.standard
}

extension EnvironmentValues {
    public var noticeTheme: NoticeTheme {
        get { self[NoticeThemeKey.self] }
        set { self[NoticeThemeKey.self] = newValue }
    }
}

extension View {
    public func noticeTheme(_ theme: NoticeTheme) -> some View {
        environment(\.noticeTheme, theme)
    }
}
