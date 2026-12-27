# Debug menu

One debug menu for every app: entitlement overrides, showing campaigns and screens without conditions, redoing onboarding, moving the clock and reading the SDK state. The app only registers what it erases and its launch scenarios.

[Japanese](debug.ja.md)

## Products

| Product | What it has | Depends on |
|---|---|---|
| `DebugCore` | `DebugMenu`, `DebugVisibility`, `DebugOverrides`, `DebugReset`, `DebugScenario`, `DebugClockRules`, `DebugLaunch`, `DebugExport`, the ports `DebugConnection`, `DebugPaywallPresenting` and `DebugOfferClearing` | `AppEnvironment` |
| `DebugSwiftUI` | `DebugMenuView`, `.debugMenu(_:)`, `.debugMenuTrigger(_:)` | `DebugCore` |
| `DebugAppGrowStack` | `stack.debugMenu(...)`, `AppGrowStackDebug`, the entitlement override, simulated purchases, the event recorder and `context.debug` | `AppGrowStackCore` |

## Setting it up

```swift
let debug = stack.debugMenu(
    resets: [
        DebugReset(id: DebugReset.onboarding, title: "Onboarding") { await onboarding.reset() },
        DebugReset(id: "records", title: "Records") { await records.eraseAll() }
    ],
    scenarios: [
        DebugScenario(id: "offer_step", title: "Offer step") { context in await Scenarios.offerStep(context) }
    ]
)
let analytics = debug.recording(AnalyticsBatchSink(app: "my_app", endpoint: endpoint, debug: debug.envelopeDebug))
let purchases = stack.purchases(debug.purchasing(.storeKit), catalog: { catalog }, overriding: debug.entitlementOverriding)
debug.connect(purchases: purchases, catalog: { catalog }, campaigns: campaigns, config: config)

RootView()
    .debugMenu(debug)

Text(appVersion)
    .debugMenuTrigger(debug)

.onOpenURL { url in if debug.handle(url) { return } }
```

Create the stack with `DebugMenu.server(.production)` to use the source chosen in the menu (development builds only). Pass `stack.campaignClock` as the `clock` of `CampaignEngine` so campaign decisions follow the moved clock. The paywall and offer windows join with `connect(paywall:offers:)` through the ports `DebugPaywallPresenting` and `DebugOfferClearing`.

## Who sees it

| Build | Environment reasons | No mark | Mark (`internal_owner`, `internal_tester`) |
|---|---|---|---|
| Development | `debug_build`, `simulator`, `xcode`, `development_signed`, `debuggable` | everything | everything |
| Test | `testflight`, `play_test` | read | read and override |
| Store | `app_store`, `play_store`, `sideloaded` | nothing (it does not open) | read |

Saved overrides are not read while the override group is hidden, so overrides made in TestFlight do nothing in an App Store build. The menu reads the groups and the entitlement again whenever it opens. It opens by shaking (development and test builds), seven taps on `.debugMenuTrigger` (the store build only with a mark), the link `https://<domain>/app/debug`, and the launch argument `-AppGrowStackDebug` (development builds). It follows the shared table `debug/visibility`.

## Items

The menu is laid out like the iOS Settings app: one line per item, a colored icon on the left, the current value on the right. The top line says what is changed ("Changed for testing: Premium · Date +3d" or "No changes"); nothing is drawn over the app. Items are ordered by how often they are used, and the ids and order are the same in Swift and Kotlin (`DebugItems`, `DebugSection`), except `debug.purchase.refund`, which is only on iOS.

| Section | id | Label | Group | What it does |
|---|---|---|---|---|
| Common | `debug.entitlement.override` | Subscription status | override | Don't change, Premium, Free or Expired, and the plan |
|  | `debug.reset.onboarding` | Redo onboarding | override | Only when the app registers the onboarding reset; also erases `first_launch` and `campaign.counts` |
|  | `debug.clock.offset` | Move the app's date | override | +1 hour, +1 day, +7 days, +30 days, a chosen date, back to today |
|  | `debug.purchase.simulate` | Test purchases without paying | override | Buy and restore ask for the result instead of calling the store |
|  | `debug.purchase.refund` | Ask for a sandbox refund | override | iOS only, after `connect(purchases:)`. Opens Apple's refund sheet for the latest sandbox purchase that is not refunded yet, and shows the answer: requested, cancelled, already requested, failed, or no purchase to refund. Whether Apple gives the refund is known later. A consumable that is already finished is found only with `SKIncludeConsumableInAppPurchaseHistory` in `Info.plist`. Erasing everything does not ask for a refund |
|  | `debug.experiment.pin` | Choose A/B test variants | override | One variant per experiment |
|  | `debug.reset.overrides` | Undo all test changes | override | Erases every change made in the menu |
| Show a screen now (ignores conditions) | `debug.present.placement` | Show by placement | override | Shows the campaign a placement would pick, ignoring conditions and limits |
|  | `debug.present.screen` | Show a screen | override | A screen with a chosen placement's values |
|  | `debug.present.campaign` | Show a campaign | override | A campaign, or one step of its flow |
|  | `debug.present.link` | Open from a link | override | Opens a `/app/preview/` link |
| Erase | `debug.reset.<id>` | Erase <title> | override | The app's resets (the title is a noun) |
|  | `debug.offers.clear` | Reset all offers | override | Erases offer windows and the offer campaigns' counts |
|  | `debug.reset.campaign.counts` | Erase screen show counts | override |  |
|  | `debug.reset.first_launch` | Erase the first open date | override |  |
|  | `debug.reset.campaign.sides` | Erase A/B test groups | override | Holdout sides and experiment assignments |
|  | `debug.reset.offers` | Erase offer timers | override |  |
|  | `debug.reset.entitlement.cache` | Erase the saved purchase check | override | The entitlement cache and unsent transactions |
|  | `debug.reset.campaign.set` | Erase settings from the server | override | The local set and bundles |
|  | `debug.reset.everything` | Erase everything and start over | override | Erases everything, renews the install id and closes the app |
| This device | `debug.internal_device` | Leave this device out of analytics | read |  |
|  | `debug.export` | Copy the current state | read | One JSON (`DebugExport`) with the boards, the changes, the last 20 traces and the last 50 events |
| Inspect | `debug.board.entitlement` | Subscription details | read | Every field of the entitlement, the store's own answer, the remote grant |
|  | `debug.board.traces` | Why a screen showed or not | read | The last 20 decision traces |
|  | `debug.board.explain` | Which screen would show now | read | Decides without showing or recording |
|  | `debug.board.events` | Sent events | read | The last 50 events |
|  | `debug.board.campaigns` | Campaigns | read |  |
|  | `debug.board.offers` | Offer timers | read |  |
|  | `debug.board.set` | Settings from the server | read | Set version, how it was read, time, ETag |
|  | `debug.board.sessions` | Session recording status | read | Only with session records |
|  | `debug.board.state` | App and device | read | Build, SDK version, ids, marks, groups, clock offset, server |
| Development | `debug.source` | Server | development | Production, staging or local; switching closes the app |
|  | `debug.scenario.<id>` | (the scenario's title) | development | The app's scenarios |

## Clock, scenarios and events

`stack.clock` is the one clock of the SDK. `stack.clock.now()` adds the menu's offset to the device time; use it for the app's own day counts. Sent event times stay real. `DebugClockRules` follows the shared table `debug/clock`.

```swift
let today = stack.clock.now()
```

Scenarios run only in development builds: from the menu (the app closes afterwards), with `-AppGrowStackScenario <id>`, or with the environment value `APPGROWSTACK_SCENARIO`. `DebugScenarioContext` has `fixClock(at:)`, `overrideEntitlement(_:)`, `simulatePurchases(_:)` and `isolate()`.

While an override or simulated purchases are on, the top line of the menu says so (`DebugMenu.summary`, `isChanged`); nothing is drawn over the app. Every event envelope carries `context.debug` with the override kinds and `clock_offset_s`. The menu sends `debug_menu_opened`, `debug_override_changed`, `debug_reset` and `debug_scenario_applied`.
