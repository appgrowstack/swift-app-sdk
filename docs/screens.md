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
  fills both from StoreKit; a non-renewing product needs `passLength`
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
  started and the sheet was up. With `useRemoteScreens` it becomes `campaign_presented`
- **Inline slots.** `RemoteScreenSlot` takes no height until a card or banner is ready
- **No dependencies.** Foundation, CryptoKit, WebKit, UIKit and SwiftUI

## Quick Start

```swift
import ScreensCore
import ScreensWebKit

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

Held while the button is on screen. The host's `visibleResolver` decides the screen (`useRemoteScreens` sets it).

```swift
TrialPanel(onTap: openPaywall)
    .remoteScreenVisible("home_trial", source: "home", facts: ["streak": .int(streak)])
```

## API

Main types.

| Type | What it is |
|---|---|
| `RemoteScreenHost` (`ScreensWebKit`) | Shows a remote screen in a web view and answers a `RemoteScreenResult` |
| `RemoteScreenRequest`, `RemoteScreenResult`, `RemoteScreenSpec` | What to show, how it ended, and a screen as the set describes it |
| `RemoteScreenBundles`, `RemoteScreenBundleFetching`, `RemoteScreenBundleStore` | Bundles fetched by sha256 and kept on the device (`FileRemoteScreenBundleStore`) |
| `RemoteScreenPurchasing` | The port the host buys and restores through; your purchase code implements it |
| `RemoteScreenEvent` | The measurements the host hands to your analytics |
| `ScreensTesting` | `MemoryRemoteScreenBundleStore`, `FakeRemoteScreenBundleFetcher`, `FakeRemoteScreenPurchasing` and `RecordingRemoteScreenSink` |
