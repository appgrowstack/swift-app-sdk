import NoticesCore
import SwiftUI

public typealias NoticeLinkHandler = @MainActor (NoticeLink) -> Void

struct NoticeLinkAction {
    let custom: NoticeLinkHandler?
    let openURL: OpenURLAction

    @MainActor
    func callAsFunction(_ link: NoticeLink) {
        if let custom { custom(link); return }
        if case .url(let url, _) = link { openURL(url) }
    }
}

public struct NoticeBadge: View {
    let count: Int
    @Environment(\.noticeTheme) private var theme

    public init(count: Int) { self.count = count }

    public var body: some View {
        if let text = NoticeText.badge(count) {
            Text(text)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(theme.badgeText)
                .padding(.horizontal, text.count > 1 ? 4 : 0)
                .frame(minWidth: 16, minHeight: 16, maxHeight: 16)
                .background(Capsule().fill(theme.badge))
                .accessibilityHidden(true)
        }
    }
}

public struct NoticeBell: View {
    let notices: AppNotices
    let action: (@MainActor () -> Void)?
    let onLink: NoticeLinkHandler?
    @State private var showsList = false
    @Environment(\.noticeTheme) private var theme

    public init(notices: AppNotices, action: (@MainActor () -> Void)? = nil, onLink: NoticeLinkHandler? = nil) {
        self.notices = notices
        self.action = action
        self.onLink = onLink
    }

    public var body: some View {
        Button {
            if let action { action() } else { showsList = true }
        } label: {
            Image(systemName: "bell")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(theme.primaryText)
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    NoticeBadge(count: notices.unreadCount).offset(x: -6, y: 8)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(notices.unreadCount > 0 ? "\(NoticeText.bell), \(NoticeText.unread(notices.unreadCount))" : NoticeText.bell)
        .sheet(isPresented: $showsList) {
            NavigationStack {
                NoticeList(notices: notices, onLink: onLink)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(NoticeText.close) { showsList = false }
                        }
                    }
            }
            .environment(\.noticeTheme, theme)
        }
    }
}

public struct NoticeKindIcon: View {
    let kind: NoticeKind
    @Environment(\.noticeTheme) private var theme

    public init(kind: NoticeKind) { self.kind = kind }

    public var body: some View {
        Image(systemName: NoticeText.symbol(kind))
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(Circle().fill(theme.color(for: kind)))
            .accessibilityHidden(true)
    }
}

public struct NoticeRow: View {
    let notice: Notice
    let now: Date
    @Environment(\.noticeTheme) private var theme

    public init(notice: Notice, now: Date = Date()) {
        self.notice = notice
        self.now = now
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            NoticeKindIcon(kind: notice.kind)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !notice.read {
                        Circle().fill(theme.unreadDot).frame(width: 7, height: 7)
                    }
                    Text(notice.title)
                        .font(notice.read ? theme.bodyFont : theme.bodyFont.weight(.bold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(NoticeText.date(notice.publishedAt, now: now))
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryText)
                }
                Text(NoticeText.excerpt(notice.body))
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 64)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(NoticeText.kind(notice.kind)), \(notice.title)")
    }
}

public struct NoticeList: View {
    let notices: AppNotices
    let onLink: NoticeLinkHandler?
    @State private var confirmsAllRead = false
    @Environment(\.noticeTheme) private var theme

    public init(notices: AppNotices, onLink: NoticeLinkHandler? = nil) {
        self.notices = notices
        self.onLink = onLink
    }

    public var body: some View {
        Group {
            if notices.notices.isEmpty {
                ContentUnavailableView(NoticeText.empty, systemImage: "bell.slash")
            } else {
                List(notices.notices) { notice in
                    NavigationLink {
                        NoticeDetail(notice: notice, notices: notices, onLink: onLink, from: .list)
                    } label: {
                        NoticeRow(notice: notice)
                    }
                    .listRowBackground(theme.background)
                    .onAppear { notices.shown(notice, surface: .list) }
                }
                .listStyle(.plain)
                .refreshable { await notices.refresh(force: true) }
            }
        }
        .background(theme.background)
        .navigationTitle(NoticeText.title)
        .toolbar {
            if notices.unreadCount > 0 {
                ToolbarItem(placement: .primaryAction) {
                    Button(NoticeText.markAllRead) { confirmsAllRead = true }
                        .tint(theme.accent)
                }
            }
        }
        .sheet(isPresented: $confirmsAllRead) {
            NoticeMarkAllReadSheet(onConfirm: {
                confirmsAllRead = false
                Task { await notices.markAllRead() }
            }, onCancel: { confirmsAllRead = false })
            .presentationDetents([.height(240)])
            .environment(\.noticeTheme, theme)
        }
        .task { await notices.refresh() }
    }
}

public struct NoticeDetail: View {
    let notice: Notice
    let notices: AppNotices?
    let onLink: NoticeLinkHandler?
    let from: NoticeOpenSource
    @Environment(\.noticeTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(notice: Notice, notices: AppNotices? = nil, onLink: NoticeLinkHandler? = nil, from: NoticeOpenSource = .list) {
        self.notice = notice
        self.notices = notices
        self.onLink = onLink
        self.from = from
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(NoticeText.date(notice.publishedAt))
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryText)
                Text(notice.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(theme.primaryText)
                if let image = notice.image {
                    NoticeImageView(image: image)
                }
                Text(NoticeText.markdown(notice.body))
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryText)
                    .tint(theme.accent)
                if let link = notice.link {
                    Button {
                        notices?.linkTapped(notice)
                        NoticeLinkAction(custom: onLink, openURL: openURL)(link)
                    } label: {
                        Text(link.label ?? NoticeText.openLink)
                            .font(theme.bodyFont.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.white)
                            .background(RoundedRectangle(cornerRadius: theme.cornerRadius).fill(theme.accent))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.background)
        .navigationTitle(NoticeText.title)
        .task {
            guard let notices, from == .list else { return }
            await notices.open(notice.id, from: .list)
            notices.closeDetail()
        }
    }
}

struct NoticeImageView: View {
    let image: NoticeImage
    @Environment(\.noticeTheme) private var theme

    var body: some View {
        AsyncImage(url: image.url) { phase in
            if let img = phase.image { img.resizable().scaledToFit() } else { theme.surface }
        }
        .aspectRatio(image.aspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius))
        .accessibilityLabel(image.alt ?? "")
        .accessibilityHidden(image.alt == nil)
    }
}

struct NoticeMarkAllReadSheet: View {
    let onConfirm: @MainActor () -> Void
    let onCancel: @MainActor () -> Void
    @Environment(\.noticeTheme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            Text(NoticeText.markAllRead)
                .font(theme.titleFont)
                .foregroundStyle(theme.primaryText)
            Text(NoticeText.markAllReadQuestion)
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            NoticePrimaryButton(title: NoticeText.markAllReadConfirm, action: onConfirm)
            Button(NoticeText.cancel, action: onCancel)
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryText)
                .frame(minHeight: 44)
        }
        .padding(20)
    }
}

struct NoticePrimaryButton: View {
    let title: String
    let action: @MainActor () -> Void
    @Environment(\.noticeTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(theme.bodyFont.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(.white)
                .background(RoundedRectangle(cornerRadius: theme.cornerRadius).fill(theme.accent))
        }
        .buttonStyle(.plain)
    }
}

public enum ImportantNoticeCardStyle: Sendable, Hashable {
    case sheet
    case modal

    public static func of(_ notice: Notice) -> ImportantNoticeCardStyle {
        notice.kind == .maintenance || notice.image == nil ? .modal : .sheet
    }
}

public struct ImportantNoticeCard: View {
    let notice: Notice
    let onLink: @MainActor () -> Void
    let onClose: @MainActor () -> Void
    @Environment(\.noticeTheme) private var theme

    public init(notice: Notice, onLink: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) {
        self.notice = notice
        self.onLink = onLink
        self.onClose = onClose
    }

    public var body: some View {
        switch ImportantNoticeCardStyle.of(notice) {
        case .sheet: sheet
        case .modal: modal
        }
    }

    private var sheet: some View {
        VStack(spacing: 16) {
            if let image = notice.image {
                NoticeImageView(image: image)
            }
            Text(notice.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(theme.primaryText)
                .multilineTextAlignment(.center)
            Text(NoticeText.excerpt(notice.body))
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Spacer(minLength: 0)
            NoticePrimaryButton(title: notice.link?.label ?? NoticeText.see, action: notice.link == nil ? onClose : onLink)
            Button(NoticeText.close, action: onClose)
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryText)
                .frame(minHeight: 44)
        }
        .padding(20)
        .background(theme.background)
    }

    private var modal: some View {
        VStack(spacing: 12) {
            Text(notice.title)
                .font(theme.titleFont)
                .foregroundStyle(theme.primaryText)
                .multilineTextAlignment(.center)
            Text(NoticeText.excerpt(notice.body))
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            NoticePrimaryButton(title: NoticeText.ok, action: onClose)
                .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: 320)
        .background(RoundedRectangle(cornerRadius: theme.cornerRadius + 4).fill(theme.background))
        .shadow(color: .black.opacity(0.15), radius: 20, y: 8)
    }
}

struct ImportantNoticeCardModifier: ViewModifier {
    let notices: AppNotices
    let onLink: NoticeLinkHandler?
    @Environment(\.noticeTheme) private var theme
    @Environment(\.openURL) private var openURL

    private func card(_ notice: Notice) -> some View {
        ImportantNoticeCard(notice: notice, onLink: {
            notices.linkTapped(notice)
            Task { await notices.cardDismissed() }
            if let link = notice.link { NoticeLinkAction(custom: onLink, openURL: openURL)(link) }
        }, onClose: {
            Task { await notices.cardDismissed() }
        })
        .environment(\.noticeTheme, theme)
        .task(id: notice.id) { await notices.cardShown() }
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { notices.card.flatMap { ImportantNoticeCardStyle.of($0) == .sheet ? $0 : nil } },
                                 set: { if $0 == nil { Task { await notices.cardDismissed() } } })) { notice in
                card(notice)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .overlay {
                if let notice = notices.card, ImportantNoticeCardStyle.of(notice) == .modal {
                    ZStack {
                        Color.black.opacity(0.4).ignoresSafeArea()
                        card(notice).padding(24)
                    }
                    .transition(.opacity)
                }
            }
    }
}

struct NoticeDetailModifier: ViewModifier {
    let notices: AppNotices
    let onLink: NoticeLinkHandler?
    @Environment(\.noticeTheme) private var theme

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { notices.presented }, set: { if $0 == nil { notices.closeDetail() } })) { notice in
            NavigationStack {
                NoticeDetail(notice: notice, notices: notices, onLink: onLink, from: .push)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(NoticeText.close) { notices.closeDetail() }
                        }
                    }
            }
            .environment(\.noticeTheme, theme)
        }
    }
}

extension View {
    public func importantNoticeCard(_ notices: AppNotices, onLink: NoticeLinkHandler? = nil) -> some View {
        modifier(ImportantNoticeCardModifier(notices: notices, onLink: onLink))
    }

    public func noticeDetail(_ notices: AppNotices, onLink: NoticeLinkHandler? = nil) -> some View {
        modifier(NoticeDetailModifier(notices: notices, onLink: onLink))
    }
}
