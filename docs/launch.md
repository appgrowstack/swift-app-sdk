# Launch

Decide in one place what appears at launch and in what order.

[Japanese](launch.ja.md)

The SDK does not decide what to show; your app, its notices or a campaign does. `LaunchQueue`
keeps the app's own launch screens from stacking.

## Features

- **One order for everything at launch.** `LaunchQueue` answers what to show now: one thing at a
  time, onboarding first, an important notice dropped after onboarding, held after a paywall, at
  most one follow-up per launch. Items it will not show this launch stay in `held`
- **Important notices fit in.** The card of an important notice (see [Notices](notices.md)) takes
  the `notice` slot
- **No dependencies.** `AppLaunchCore` needs only Foundation, and the order is pure, so it runs
  under `swift test` on macOS

## Quick Start

```swift
import AppLaunchCore
import NoticesCore
import NoticesSwiftUI
import SwiftUI

enum LaunchScreen: LaunchItem {
    case onboarding, notice

    var slot: LaunchSlot {
        switch self {
        case .onboarding: .onboarding
        case .notice: .notice
        }
    }
}

struct RootView: View {
    let notices: AppNotices
    @State private var launch = LaunchQueue<LaunchScreen>()

    var body: some View {
        Text("Home")
            .task {
                await notices.refresh()
                if notices.card != nil { launch.add(.notice) }
                if case let .present(screen) = launch.next { launch.presented(screen) }
            }
            .importantNoticeCard(notices)
            .onChange(of: notices.card) { _, card in
                if card == nil { launch.dismissed(.notice) }
            }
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
| `LaunchItem`, `LaunchSlot` | Your own type for what may show at launch, and the priority slots (`onboarding`, `notice`, `followUp`, `sheet`) |

## Startup stages

`Startup` runs the app's launch as named stages. Each stage has a time limit; past it, the launch moves on and the stage keeps running behind. Stages in `.together` start at once, so one OS call that does not come back cannot hold up the others. Each stage sends `startup_stage` (`stage`, `ms`, `result`: `ok`, `timeout` or `failed`).

```swift
import AppLaunchCore

let startup = Startup([
    .stage("session", limit: .seconds(2)) { await session.start() },
    .together([
        StartupStage("notifications", limit: .seconds(1)) { await notifications.refreshPermission() },
        StartupStage("catalog", limit: .seconds(3)) { try await purchases.loadCatalog() },
        StartupStage("campaigns", limit: .seconds(3)) { await runtime.refresh() },
    ]),
    .stage("home", limit: .seconds(1)) { await home.load() },
], analytics: analytics)

await startup.run()
```

Without `SetupAppGrowStack`, pass `report:` and send `StartupStageRecord.eventName` yourself. `records` and `isFinished` say what happened. Keep stage names lower snake case.
