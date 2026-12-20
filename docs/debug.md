# Debug menu

One debug menu for every app: entitlement overrides, showing campaigns and screens without conditions, redoing onboarding, moving the clock and reading the SDK state. The app only registers what it erases and its launch scenarios.

[Japanese](debug.ja.md)

## Products

| Product | What it has | Depends on |
|---|---|---|
| `DebugCore` | `DebugMenu`, `DebugVisibility`, `DebugOverrides`, `DebugReset`, `DebugScenario`, `DebugClockRules`, `DebugLaunch`, `DebugExport`, the ports `DebugConnection`, `DebugPaywallPresenting` and `DebugOfferClearing` | `AppEnvironment` |
| `DebugSwiftUI` | `DebugMenuView`, `DebugBanner`, `.debugMenu(_:)`, `.debugMenuTrigger(_:)` | `DebugCore` |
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

| Group | Items |
|---|---|
| Read | `debug.board.state`, `debug.board.entitlement`, `debug.board.set`, `debug.board.campaigns`, `debug.board.traces`, `debug.board.explain`, `debug.board.events`, `debug.board.sessions`, `debug.board.offers`, `debug.export`, `debug.internal_device` |
| Override | `debug.entitlement.override`, `debug.purchase.simulate`, `debug.present.placement`, `debug.present.campaign`, `debug.present.screen`, `debug.present.link`, `debug.reset.<id>`, `debug.reset.everything`, `debug.clock.offset`, `debug.experiment.pin`, `debug.offers.clear` |
| Development | `debug.source`, `debug.scenario.<id>` |

The SDK erases `campaign.counts`, `campaign.sides`, `campaign.set`, `entitlement.cache`, `offers`, `first_launch` and `overrides`. When the app registers `DebugReset.onboarding`, redoing onboarding also erases `first_launch` and `campaign.counts`. `debug.reset.everything` erases everything, makes a new install id and closes the app. `debug.export` copies one JSON (`DebugExport`) with the boards, the overrides, the last 20 traces and the last 50 events.

## Clock, scenarios and events

`stack.clock` is the one clock of the SDK. `stack.clock.now()` adds the menu's offset to the device time; use it for the app's own day counts. Sent event times stay real. `DebugClockRules` follows the shared table `debug/clock`.

```swift
let today = stack.clock.now()
```

Scenarios run only in development builds: from the menu (the app closes afterwards), with `-AppGrowStackScenario <id>`, or with the environment value `APPGROWSTACK_SCENARIO`. `DebugScenarioContext` has `fixClock(at:)`, `overrideEntitlement(_:)`, `simulatePurchases(_:)`, `isolate()` and `hideBanner()`.

While an override or simulated purchases are on, a banner shows on top of every screen (`.debugMenu(_:)` moves the app's view down by `DebugBanner.height` so the banner covers nothing; `DebugScenarioContext.hideBanner()` hides it for screenshots), and every event envelope carries `context.debug` with the override kinds and `clock_offset_s`. The menu sends `debug_menu_opened`, `debug_override_changed`, `debug_reset` and `debug_scenario_applied`.
