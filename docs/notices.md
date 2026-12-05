# Notices

Put a list of notices in the app that people can read later, show the unread count on a bell, and
show an important notice once at launch.

[Japanese](notices.ja.md)

News from the team, new features, maintenance and outages, and "support replied" all arrive in the
same list. The read state lives on the server, so it follows the person to a new phone.

## Features

- **A bell with a badge.** `NoticeBell` sits at the right end of the top bar. A red badge on its
  corner shows the unread count (`99+` above 99). Tapping it opens the list in a sheet, or calls
  your own `action:`
- **A list to read later.** `NoticeList` shows one row per notice: a round icon for the kind, the
  title (bold with a dot while unread), one line of the body and the date (time today, then
  "Yesterday", the weekday within a week, then month/day). Opening a notice marks it as read;
  opening the list alone does not. "Mark all as read" asks first
- **A detail screen.** `NoticeDetail` shows the date, title, a large image, the body (short
  Markdown) and one button for the link
- **An important notice at launch.** `.importantNoticeCard(_:)` shows the server's card once. A new
  feature with an image slides up as a sheet with a large image and one main button; one without an
  image, and maintenance, is a small dialog with one "OK" button. Showing or closing it marks it as
  read
- **Opens from a push.** A push whose `route` is `notices/<id>` opens that notice with
  `open(id, from: .push)`; `.noticeDetail(_:)` shows it
- **Your theme.** `NoticeTheme` takes the accent, badge, background and text colors, the corner
  radius and the fonts. Labels in English and Japanese
- **Works offline.** The last list is saved on the device, so the badge shows before the network
- **Counts what happens.** `notice_shown`, `notice_opened` and `notice_link_tapped` go to
  `NoticeEvents`; send them to your analytics

## Quick Start

```swift
import NoticesAppGrowStack
import NoticesCore
import NoticesSwiftUI
import SwiftUI

@MainActor let notices = AppNotices(
    source: stack.noticeSource(),
    events: NoticeEventsClosure { event in analytics.track(name: event.name, props: event.props) }
)

struct HomeView: View {
    var body: some View {
        NavigationStack {
            Text("Home")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NoticeBell(notices: notices, onLink: { link in router.open(link) })
                    }
                }
        }
        .importantNoticeCard(notices, onLink: { link in router.open(link) })
        .noticeDetail(notices, onLink: { link in router.open(link) })
        .noticeTheme(NoticeTheme(accent: .orange, cornerRadius: 16))
        .task { await notices.refresh() }
    }
}

func didTapPush(route: String) {
    guard let id = NoticeRoute.noticeID(fromRoute: route) else { return }
    Task { await notices.open(id, from: .push) }
}
```

### Connecting to a server

`NoticesCore` takes any `NoticeSource` (`StaticNoticeSource` for notices bundled in the app). To read notices from an AppGrowStack server, use `stack.noticeSource()` from `NoticesAppGrowStack` ([AppGrowStack connectors](appgrowstack.md)).

## API

Main types.

| Type | What it is |
|---|---|
| `AppNotices` | The notices of this install: `notices`, `unreadCount`, `card`, `presented`, `refresh(force:)`, `markRead(_:)`, `markAllRead()`, `open(_:from:)`, `closeDetail()`, `cardShown()`, `cardDismissed()`, `shown(_:surface:)`, `linkTapped(_:)` |
| `Notice`, `NoticeKind`, `NoticeImportance`, `NoticeImage`, `NoticeLink`, `NoticeFeed` | One notice and the list the server returns |
| `NoticeSource`, `NoticeStore` | Where notices come from and where the last list is saved (`UserDefaultsNoticeStore`, `MemoryNoticeStore`) |
| `NoticeEvents`, `NoticeEvent` | The three events, with `name` and `props` |
| `NoticeRoute` | Reads the notice id out of a push's `route` |
| `NoticeBell`, `NoticeBadge`, `NoticeList`, `NoticeRow`, `NoticeDetail`, `ImportantNoticeCard` (`NoticesSwiftUI`) | The views |
| `.importantNoticeCard(_:onLink:)`, `.noticeDetail(_:onLink:)`, `.noticeTheme(_:)` | Modifiers for the launch card, the notice opened from a push, and the theme |
