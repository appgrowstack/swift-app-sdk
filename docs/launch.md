# Launch

Draw a what's-new card from a campaign's values, and decide in one place what appears at launch and in what order.

[Japanese](launch.ja.md)

The SDK does not decide which version shows what, or to whom; your app or a campaign does. It
draws the card and keeps the app's own launch screens from stacking.

## Features

- **One what's-new card.** `WhatsNewCard` puts an illustration on the upper half to 60 percent,
  then a heading, one line, one button and a close button. It respects Reduce Motion
- **Values that decode as they are.** `WhatsNewCardContent` (`headline`, `body`, `image`,
  `primary_label`) and `WhatsNewImage` (an asset name, or an HTTPS image with its size) decode
  straight from a campaign's JSON values
- **Your own illustration.** Pass `art:` to draw it yourself, such as one that moves; it is told to
  stand still when Reduce Motion is on (`WhatsNewArtContext.animates`). Without it,
  `WhatsNewImageView` draws the image
- **One order for everything at launch.** `LaunchQueue` answers what to show now: one thing at a
  time, onboarding first, what's new dropped after onboarding, held after a paywall, at most one
  follow-up per launch. Items it will not show this launch stay in `held`
- **Labels in English and Japanese**, replaceable with `WhatsNewLabels`
- **No dependencies.** `AppLaunchCore` needs only Foundation, and the order is pure, so it runs
  under `swift test` on macOS

## Quick Start

```swift
import AppLaunchCore
import SwiftUI
import WhatsNewUI

enum LaunchScreen: LaunchItem {
    case onboarding, whatsNew

    var slot: LaunchSlot {
        switch self {
        case .onboarding: .onboarding
        case .whatsNew: .whatsNew
        }
    }
}

struct RootView: View {
    @State private var launch = LaunchQueue<LaunchScreen>([.whatsNew])

    // In an app with campaigns, these values come from the campaign.
    private let card = WhatsNewCardContent(
        headline: "Dark mode is here",
        body: "Turn it on in Settings."
    )

    var body: some View {
        Text("Home")
            .onAppear(perform: showNext)
            .sheet(isPresented: showsWhatsNew) {
                WhatsNewCard(card, onPrimary: close, onClose: close)
            }
    }

    private var showsWhatsNew: Binding<Bool> {
        Binding(get: { launch.presenting == .whatsNew }, set: { if !$0 { close() } })
    }

    private func showNext() {
        if case let .present(screen) = launch.next { launch.presented(screen) }
    }

    private func close() {
        launch.dismissed(.whatsNew)
        showNext()
    }
}
```

### Connecting to a server

This feature works on its own. To connect it to an AppGrowStack server, add the matching connector product from [AppGrowStack connectors](appgrowstack.md) instead of wiring a server here.

## API

Main types.

| Type | What it is |
|---|---|
| `LaunchQueue` | Decides what appears at launch, one thing at a time. Feed it `LaunchItem`s; it answers a `LaunchStep` |
| `LaunchItem`, `LaunchSlot` | Your own type for what may show at launch, and the priority slots |
| `WhatsNewCardContent`, `WhatsNewImage` | What the card shows: the values of a `whats_new` campaign |
| `WhatsNewCard`, `WhatsNewImageView`, `WhatsNewLabels` (`WhatsNewUI`) | The card view, its illustration and its button labels |
