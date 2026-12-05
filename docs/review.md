# Review

Open the system's App Store rating prompt from code outside the view tree, only once the screen has settled.

[Japanese](review.ja.md)

`RequestReviewAction` only exists in the SwiftUI environment, so code that decides to ask cannot
call it. `ReviewRequestBridge` carries one request from that code to a view, and the view calls the
system. The SDK does not decide when, whom or how often to ask; your app or a campaign does.

## Features

- **The system prompt only.** It calls `RequestReviewAction` from the view tree. No custom dialog,
  no pre-prompt, no branch on satisfaction, no incentives
- **Only when the screen is free.** A request waits 1.8 seconds for the screen to settle, and is
  dropped if the app leaves the foreground or something is presented over the screen meanwhile
- **A clear outcome.** `requestSystemPrompt()` returns `ReviewAskOutcome`: `.requested`, or
  `.abandoned` with a `ReviewAbandonment` reason (`noHost`, `alreadyPending`, `sceneInactive`,
  `obstructed`, `interrupted`)
- **A write-review link** (`WriteReviewLink`) for a settings row the person taps themselves.
  `AppStoreID` refuses anything but digits, so a placeholder never becomes a link
- **No dependencies.** StoreKit and SwiftUI stay in `ReviewSwiftUI`; `ReviewCore` needs only
  Foundation

## Quick Start

```swift
import ReviewCore
import ReviewSwiftUI
import SwiftUI

struct ContentView: View {
    @State private var review = ReviewRequestBridge()
    @State private var isSheetPresented = false

    var body: some View {
        VStack(spacing: 16) {
            Button("Finish") {
                Task {
                    // Call this when your own rule decides to ask.
                    let outcome = await review.requestSystemPrompt()
                    if case let .abandoned(reason) = outcome {
                        print("Not asked:", reason.rawValue)
                    }
                }
            }
            if let id = AppStoreID("1234567890") {
                Link("Rate on the App Store", destination: WriteReviewLink.url(for: id))
            }
        }
        // Apply once, near the root. Pass true while a sheet or dialog is showing.
        .reviewRequests(review, suppressed: isSheetPresented)
    }
}
```

### Connecting to a server

This feature works on its own. To connect it to an AppGrowStack server, add the matching connector product from [AppGrowStack connectors](appgrowstack.md) instead of wiring a server here.

## API

Main types.

| Type | What it is |
|---|---|
| `ReviewRequestBridge` (`ReviewSwiftUI`) | Carries a request for the system's rating prompt from code outside the view tree to a view |
| `ReviewAskOutcome`, `ReviewAbandonment` | What happened to a request |
| `WriteReviewLink`, `AppStoreID` | The link to the App Store's write-a-review page |
