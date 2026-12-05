# Support

Add in-app support to a small app: a contact form that attaches what you need to answer, and help articles the person can search before writing.

[Japanese](support.ja.md)

Requests go to a transport you choose: a mail to your support address, or a support server that
also brings the person's requests and replies into the app.

## Features

- **Answers before the request.** While the person types, the form shows help articles that may
  already answer it (`HelpSearch` also works for Japanese and other languages written without
  spaces)
- **Context attached.** App version, build, OS, device model, channel, subscription state, the
  screen the form came from, the recorded session, recent events (typed) and in-app campaigns
  shown. Nothing the person typed elsewhere in the app
- **Works on its own.** `MailSupportTransport` opens a mail to you with the context as readable
  lines below the text; `BundledHelpArticles` reads the articles shipped in the app
- **The transport decides the rest.** `SupportTransport` says what it can do (`capabilities`). With
  replies, the app lists the person's requests and `SupportCenter.unreadCount` gives the badge. With
  images, the form takes up to four screenshots, re-encoded as JPEG under 5 MB with metadata
  removed. The views hide what the transport cannot do
- **Nine languages built in.** The views' words in English, Japanese, Korean, Simplified and
  Traditional Chinese, Spanish, Brazilian Portuguese, German and French. `SupportStrings.forLanguage`
  picks one from `SupportCenter.lang`; pass your own `SupportStrings` for any other language
- **Hides the person's words from a screen recorder.** The subject, body, email and reply fields,
  request titles and messages are handed to `supportPrivateContent { part, content in … }`, so the
  app can wrap them in its recorder's mark (for `SessionsSwiftUI`:
  `AnyView(content.sessionMask())`). Support knows no recorder
- **No dependencies.** Foundation, ImageIO and Observation (UIKit or AppKit only to open the mail);
  SwiftUI only in `SupportSwiftUI`

### Strings

`SupportStrings.english` and `.japanese` are built in, and `SupportStrings.forLanguage(_:)` picks one
of them. For other languages, copy `.english`, replace the fields from your app's string catalog,
and pass it as `strings:`.

## Quick Start

```swift
import SupportCore
import SupportSwiftUI
import SwiftUI

@MainActor let support = SupportCenter(
    transport: MailSupportTransport(to: "support@example.com"),
    articles: BundledHelpArticles(resource: "help"),      // help.json in the app bundle
    lang: "en",
    context: { screen in
        SupportContext.current(channel: .appStore, isPremium: false, screen: screen)
    }
)

struct SettingsView: View {
    var body: some View {
        List {
            NavigationLink("Help") { HelpArticlesView(center: support, screen: "settings") }
                .badge(support.unreadCount)
            // Or straight to the form, e.g. from the subscription screen
            NavigationLink("Contact us") {
                SupportFormView(center: support, screen: "settings", category: .billing)
            }
        }
    }
}
```

With a transport that has replies, call `await support.refresh()` on return to the foreground to
pick up new replies.

### Connecting to a server

This feature works on its own. To connect it to an AppGrowStack server, add the matching connector product from [AppGrowStack connectors](appgrowstack.md) instead of wiring a server here.

## API

Main types.

| Type | What it is |
|---|---|
| `SupportCenter` | The state the support views read: the install's requests, help articles and unread replies |
| `SupportTransport` | Where a request goes: `MailSupportTransport` opens a mail, a connector talks to a server |
| `HelpArticleSource`, `HelpSearch`, `BundledHelpArticles` | Help articles to search before writing |
| `SupportContext` | What is attached to every request |
| `SupportFormView`, `SupportTicketsView`, `SupportThreadView`, `HelpArticlesView`, `SupportStrings` (`SupportSwiftUI`) | The views and their words in nine languages |
| `SupportPrivatePart` | The parts that hold what the person wrote, for your recorder's mask |
