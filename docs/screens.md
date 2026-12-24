# Screens

Show marketing screens (paywalls, offers, announcements, home cards) built as HTML bundles, in a locked-down web
view that feels native: the close button, the presentation, the purchase sheet and the price text stay native.

## Features

- **Bundles named by their hash.** Each screen is one HTML file (JS, CSS, images and animations inside). Bundles
  are fetched when a set arrives and opened only if their bytes still hash to the set's sha256
- **Locked down.** Opened from `ags-screen://<sha256>/` with a content security policy that allows only the bundle's own script and no network, no
  navigation outside the bundle, no persistent storage, every permission and JS dialog refused
- **Native feel.** Loaded off screen and presented with UIKit only after the bundle says `ready`; a warm web view;
  a native close button from the first frame; text size, dark mode, Reduce Motion and the safe area handed to CSS
- **Paywalls as sheets.** A paywall or full screen with `presentation: "sheet"` opens as a large page sheet (rounded
  top corners, a grabber, the screen behind showing at the top) with the native close button. Swiping down closes it
  as `dismiss.swipe` says
- **Your views stay in place.** A full screen covers the app without taking its views out of the window, like
  SwiftUI's `fullScreenCover`: `onAppear`, `onDisappear` and `.task` of the view behind do not run when it opens or closes
- **Close button side.** The screen's `close` puts the native close button at the top of the start side (`start`:
  top left in left-to-right languages, top right in right-to-left ones such as Arabic or Hebrew) or the end side
  (`end`). Without `close` it stays at the top right
- **Fallbacks.** A host too old, a missing bundle, a hash mismatch or no `ready` within 1.5 seconds moves to the
  screen's fallback, then to your own screen (`skipped`)
- **Native purchases.** The bundle asks to buy a package; only packages of the Offering given to the person, once
  the store's prices are loaded. Prices are the store's strings, never written in the bundle. A placement listed in
  the set's `placement_offerings` sells that Offering instead of the person's price tier; `products(offering:)` and
  `purchase(packageID:offering:)` get its id. A second `purchase` while one is running gets the same answer and
  records nothing, so a double tap buys once and sends one `paywall_purchase_result`
- **Plan prices.** `RemoteScreenProduct` carries `pricePerDay` (`price_per_day`) and, for a pass that does not
  renew, `period: .pass` with `passLength` (`pass_length`). `RemoteScreenProduct.storeKit(_:packageID:passLength:)`
  fills both from StoreKit; a non-renewing product needs `passLength`. It also sends the price as a number,
  `priceAmountMicros` (`price_amount_micros`, the price times 1,000,000) with `currencyCode` (`currency_code`, ISO 4217),
  so a screen can show what 12 months of the monthly plan would cost next to the yearly plan. With RevenueCat, use
  `.with(priceAmountMicros: RemoteScreenProduct.micros(storeProduct.price), currencyCode: storeProduct.currencyCode)`
- **Paywall records.** A paywall also records `paywall_shown` (with `nth`, when the sheet starts to come up), `paywall_purchase_tapped`,
  `paywall_purchase_result` (with `sheet_s`) and `paywall_closed`, with the same fields as the Kotlin SDK.
  `source` is the request's `source` (what opened the paywall), or the placement without it. `nth` comes from
  `paywallCount:`; pass the install's count to keep it across launches
- **Held per screen.** `host.visible(_:source:facts:)`, or `.remoteScreenVisible("home_trial", facts:)` on the
  button that opens it, loads the screen off screen while its CSS animations stay paused. The page's values
  (`lang`, `region`, the screen's facts, the products, the placement and the screen) are in
  `window.agsScreenContext` before its script runs. The web view is kept per screen content, language and
  Offering, up to three, and stays after it is shown: closing it pauses the page and sends `{push: "reset"}`, so
  the next tap shows it again without loading. Another placement with the same screen uses the same page. New
  facts or prices are pushed with `{push: "update", context}` instead of loading again. The visible ones and then
  the most shown are kept; screens are dropped on a memory warning and when a new set changes their content.
  Nothing is recorded until it is shown: `screen_shown` then says `prepared: true` and `ready_ms` counts from
  `present` to the screen being shown. `screen_closed.seconds` counts from when it was shown
- **No wait after the tap.** `present` opens the sheet at once. A page that is not `ready` within 300 ms after the
  sheet starts is closed and your own paywall is shown instead (`skipped`); the page stays held for the next tap.
  `present(_:registeredAtMs:presented:)` calls `presented` once with a `RemoteScreenPresented`: the screen,
  `render` (`prepared`, `opened` or `fallback`), why no held screen was used (`RemoteScreenHeldMiss`: `none`,
  `key_mismatch`, `evicted`, `stale_set`, `failed` or `not_prepared`), for a fallback why
  (`RemoteScreenFallbackReason`: `not_ready`, `failed` or `no_presenter`) and when the screen was ready, the sheet
  started and the sheet was up. With `CampaignRuntime` it becomes `campaign_presented`
- **Inline slots.** `RemoteScreenSlot` takes no height until a card or banner is ready
- **Banners over the app.** A banner with `presentation: "overlay"` slides in at the top of the window without
  blocking the screen under it and closes itself after `dismiss.after_seconds` (3 to 10, 6 by default). A tap runs
  the banner's own `action`. `RemoteScreenSpec.isOverlay` tells it apart from an inline banner (`isInline`)
- **No dependencies.** Foundation, CryptoKit, WebKit, UIKit and SwiftUI

## Quick Start

```swift
import CampaignCore
import CampaignWebKit

let host = RemoteScreenHost(
    bundles: RemoteScreenBundles(fetcher: MyBundleFetcher()),
    purchasing: MyPurchases(),
    actions: [RemoteScreenAppAction("open_habit_new", args: ["template": .init(.string, required: true)]) { args in
        openHabitNew(template: args["template"]?.string)
    }],
    urlHosts: ["example.com"],
    paywallCount: { OccurrenceCount.next("paywall_shown") },
    record: { event in analytics.track(event.name, event.props) }
)
host.warmUp()
await host.prefetch(screens)

let result = await host.present(RemoteScreenRequest(
    screen: screens[0], placement: "locked_feature", source: "limit", campaign: "paywall_locked_feature", offering: "default",
    facts: ["habit_name": .string("Run")]
))
if result == .skipped { showBuiltInPaywall() }
```

Inline:

```swift
VStack {
    RemoteScreenSlot("home_top", facts: ["achieved_count": .int(count)])
    HabitList()
}
.environment(\.remoteScreenHost, host)
```

Held while the button is on screen. The host's `visibleResolver` decides the screen (`CampaignRuntime` sets it).

```swift
TrialPanel(onTap: openPaywall)
    .remoteScreenVisible("home_trial", source: "home", facts: ["streak": .int(streak)])
```

## Campaign Runtime

`CampaignRuntime` runs a `screen` campaign from the tap to the record. The app gives it only the placement names,
the facts by name and the host. It reads the facts, decides on the device, picks the Offering, holds and shows the
screen through the host, and records `campaign_shown`, `campaign_presented` and how the screen ended.

When a paywall closes without a purchase, the runtime sends the decline signal and opens the follow-up placement
itself: `paywall_declined` (`placement`, `campaign`, `screen`, `plan_selected`, `seconds`, `via`) then `after_decline`;
`paywall_purchase_abandoned` (`product`) then `after_abandon` when the purchase sheet was cancelled; `paywall_purchase_failed`
then `after_fail` when the purchase failed. The signal's props go to the campaign's `signal_where`. `register` returns
`purchased` when the follow-up sold. Your own paywall reports its close with `runtime.paywallClosed(CampaignPaywallClose(…))`,
which does the same. A follow-up placement never opens another one. The runtime counts the declines on the device
(`campaigns.paywallDeclines`) and gives them to a screen that lists the fact `paywall_declines`. A page can send
`track("plan_selected")` so the signal carries `plan_selected`.

- **Facts by name.** `facts.provide(_:_:)` reads a device fact at each decision. `facts.provide(_:cached:)` is for
  a fact that needs the network: it is read by `refresh()` and `facts.invalidate(_:)`, and the tap only reads the
  kept value. `invalidate` also pushes new values to the screens held for visible placements
- **Screens after an event.** The runtime sets `engine.presentScreen`, so a screen chosen from an event opens at
  `on_event` through the same host; `present(_:)` shows a `CampaignScreenChoice` the same way. With no bundle on the
  device it records `screen_failed(bundle_missing)` and shows nothing, since `on_event` has no screen of the app
- **Placements.** `register(_:source:tappedAt:)` answers `purchased`, `closed` or `skipped` (no campaign, a
  holdout, an inline kind, or a page that could not open; show your own screen). `source` is what opened the
  paywall (the catalog's `PaywallSource`) and goes into every `paywall_*` record. `tappedAt` is
  `ContinuousClock.now` at the tap; `campaign_presented` counts every step from it
- **Held while visible.** `visible(_:source:)` peeks without recording and holds the screen; `hidden(_:)` stops
  refreshing it when facts change. `.remoteScreenVisible` and `RemoteScreenSlot` go through the same runtime
- **Pricing.** `CampaignPricing` gives the person's price tier, the assignment source, the storefront, how to
  refresh them and what to do when a paywall shows the person's tier. A placement in the set's
  `placement_offerings` sells that Offering. `priceTier()` is the tier for your own paywall
- **Refresh.** `refresh()` refreshes the pricing, the cached facts and the set, drops held screens the set no
  longer has and fetches the new bundles
- **Preview.** `preview(_:)` sets `CampaignEngine.preview`. The connector passes the campaigns of a preview link ([Build environment](environment.md))

```swift
import CampaignCore
import CampaignWebKit

let runtime = CampaignRuntime(engine: campaigns, screens: host, pricing: CampaignPricing(
    personTier: { savedTier }, assignmentSource: { "app_transaction" }, storefront: { await Storefront.current?.countryCode }
))
runtime.facts.provide("habit_count") { .int(habits.count) }
runtime.facts.provide("trial_eligible", cached: { .bool(await purchases.isTrialEligible()) })
await runtime.refresh()

habits.onChange { Task { await runtime.facts.invalidate(["habit_count"]) } }

TrialPanel(onTap: { tappedAt in
    Task { if await runtime.register("home_trial", source: "home", tappedAt: tappedAt) == .skipped { showBuiltInPaywall() } }
})
.task { await runtime.visible("home_trial", source: "home") }
.onDisappear { runtime.hidden("home_trial") }
```

## API

Main types.

| Type | What it is |
|---|---|
| `CampaignRuntime`, `CampaignFacts`, `CampaignPricing`, `CampaignPlacementResult` | Runs a `screen` campaign from the tap; the facts by name; the person's pricing; what `register` answers |
| `CampaignScreenPresenting` | The port the runtime shows screens through; `RemoteScreenHost` implements it |
| `RemoteScreenHost` (`CampaignWebKit`) | Shows a remote screen in a web view and answers a `RemoteScreenResult` |
| `RemoteScreenRequest`, `RemoteScreenResult`, `RemoteScreenSpec` | What to show, how it ended, and a screen as the set describes it |
| `RemoteScreenBundles`, `RemoteScreenBundleFetching`, `RemoteScreenBundleStore` | Bundles fetched by sha256 and kept on the device (`FileRemoteScreenBundleStore`) |
| `RemoteScreenPurchasing` | The port the host buys and restores through; your purchase code implements it |
| `RemoteScreenEvent` | The measurements the host hands to your analytics |
| `CampaignTesting` | `MemoryRemoteScreenBundleStore`, `FakeRemoteScreenBundleFetcher`, `FakeRemoteScreenPurchasing` and `RecordingRemoteScreenSink` |
