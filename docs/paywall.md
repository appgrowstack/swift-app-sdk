# Paywall

The app calls a placement by name and the SDK shows the paywall the campaign set chose, buys, follows the campaign's gate and calls the app's next step. The app keeps only the placement names, the next steps, its facts and its actions.

[Japanese](paywall.ja.md)

## Products

| Product | Contents | Depends on |
|---|---|---|
| `CampaignCore` | `Paywall`, `PaywallOutcome`, `PaywallPreview`, `PaywallRules`, `ScreenFlow`, `OfferWindows`, `OfferWindowRules`, `PaywallPresenting`, `MinimalPaywallModel`, `PaywallBundledFile` | `PurchasesCore` |
| `CampaignSwiftUI` | `MinimalPaywall` (the native paywall shown when nothing can be read) | `CampaignCore` |
| `CampaignWebKit` | `RemoteScreenHost` as the `PaywallPresenting` | `CampaignCore` |
| `CampaignTesting` | `FakePaywallPresenter`, `FakeOfferWindowServer` | `CampaignCore` |
| `CampaignAppGrowStack` | `stack.paywall(...)`, `stack.offerWindows()`, `AppGrowStackOfferWindowServer`, `AppGrowStack.bundledCampaigns()` | `AppGrowStackCore` |

## Calling a placement

```swift
let purchases = stack.purchases(.storeKit, catalog: { catalog })
let host = stack.remoteScreenHost(purchases: purchases, record: record)
let paywall = stack.paywall(runtime: runtime, host: host, purchases: purchases, record: record)

paywall.register("feature_locked") { openInsights() }
let outcome = await paywall.recommend("onboarding_end")
let opened = await paywall.open("settings")
let preview = await paywall.presentationResult("onboarding_end")
```

`register` calls the next step when the gate allows it. `recommend` is for a paywall the app offers on its own (the end of onboarding, a limit reached): it follows the campaign's conditions and limits and returns `PaywallOutcome` (`entitled`, `purchased`, `restored`, `closed`, `skipped`), where `skipped` means nothing was shown: no campaign was picked, or its screen could not be shown in time. `open` is for a paywall the person asked for by tapping ("See plans", a locked feature): it never ends silently. When the conditions pick nothing it shows the placement's campaign without its conditions, then the minimal paywall with a close button, and returns `PaywallOpenOutcome` (`entitled`, `purchased`, `restored`, `closed`, `unavailable`), which has no `skipped`. When the picked screen cannot be shown in time, `open` goes on to the minimal paywall, and returns `unavailable` when that cannot be shown either. The minimal paywall that `open` shows always has a close button. `closed` means that something was shown and is gone: the person closed it, another person signed in, or a later step of a flow could not open. `prepare("settings")`, called when the button appears, makes the screen that `open` would show, also for a person whom the conditions leave out. Use `open` behind every button and `recommend` everywhere else. A person who is already Premium skips the paywall, except on the placements in `Paywall.forEntitledPlacements`. With `gate: purchase` the next step runs only after buying or restoring; with `gate: none` it also runs after closing. `close_button: never` hides the close button and `if_follow_up` shows it only when a follow-up campaign (`after_decline`) would open. When the entitlement arrives while the paywall is shown, the paywall closes. An app with its own paywall reports its close with `reportClosed(_:)`.

## Flows and offer windows

A screen campaign has either `screen` or `flow`. The SDK walks the flow with `PaywallRules.flowStep` (the shared table `paywall/flow`): the step's result (`close`, `purchased`, `restored`, `failed`, `expired`) or the name the screen passed to `next(name)` picks the next step. When a follow-up flow over a `gate: purchase` paywall ends without buying, the original paywall comes back with the offer banner, and `openOffer()` opens the step of the open offer again.

The first time a step with an `offer` is shown, `OfferWindows` opens the window on the device, sends `PUT /v1/pricing/offer-windows/:offer` and resends at the next `sync()` when it could not be sent. The earlier start wins, windows from other devices are added when the person's values are read (`GET /v1/people/me`, at most once in 15 minutes), and a purchase of the offer's offering marks the window used. The screen's context has `offer` (`id`, `state`, `ends_at`) while the window is open and `closable: false` when the close button is hidden. The rules follow the shared table `paywall/offer-window`.

## When nothing can be read

The order is the last set read, then the bundled file `appgrowstack-campaigns.json`, then `MinimalPaywall`. The bundled file is `{"set": <signed set>, "bundles": {"<sha256>": "<HTML>"}}`; the set's signature is checked with the app's public keys and each bundle with its hash. `MinimalPaywall` shows the app name, the `default` Offering, restore and the links to the terms and the privacy policy, and is shown for `gate: purchase`, for a placement whose `fallback_gate` is `purchase`, and when `open` can show nothing else.

Each plan has its name in the store (`PurchasePackage.displayName`), its price and period, and what is paid today. With an intro offer the person can use, it says the first period with its price and the price after it. When a plan renews, the screen also says that it renews automatically and where to cancel. A product bought once has no such text. Prices and periods come from the product. A `StorePurchasing` that gives no `displayName`, such as `RevenueCatPurchasing`, gets a name made from the plan ("Yearly plan"). The words are in English and Japanese (`MinimalPaywallText`).

The links come from the set's `legal`. Pass your own at launch so that they are there when no set was ever read:

```swift
paywall.fallbackLegal = CampaignLegal(terms: termsURL, privacy: privacyURL)
```

The set's links are used when it has them. Without either, no links are shown.

`MinimalPaywall` cannot be closed by default. An app that people can use without buying names the placements where it can be closed:

```swift
paywall.closableMinimalPlacements = ["settings", "feature_locked"]
```

On those placements it has a close button, `present` returns `closed` when it is closed and the next step does not run, and `presentationResult` answers `closeButton: true`. An app that opens a `MinimalPaywallModel` itself sets `closable` on the model.

## The debug menu

`debugPlacements()`, `debugScreens()`, `presentIgnoringConditions(placement:)`, `present(screen:placement:)` and `explain(placement:)` on `Paywall`, and `debugOfferWindows()` and `clearOfferWindows(includingServer:)` on `OfferWindows`, are what the debug menu reads.

## Testing

`FakePaywallPresenter` records each step (screen, flow step, close button, offer banner) and ends it with `end(_:)` or `purchase(_:)`. `FakeOfferWindowServer` answers the offer window API in memory.
