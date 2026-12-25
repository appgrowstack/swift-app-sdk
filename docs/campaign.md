# Campaign

Show the right thing to the right person inside your app without shipping a new build, with the decision made on the device.

[Japanese](campaign.ja.md)

A campaign names one of your app's own screens (a placement), the values to fill it with, the event
that triggers it, who it is for, how often, and who is held out for comparison.

## Features

- **Your screens only.** A campaign can show only placements your app registered and that passed
  review in your binary. No downloaded UI and no visual design in the SDK, except a `screen` campaign's remote screen
- **Ready-made types.** `trial_offer`, `review_ask` (the system's rating prompt, nothing in front of
  it) and `cross_promo` come with their default placements and actions
  (`CampaignTemplate`)
- **A pure decision with reasons.** `CampaignRules.decide` reads no clock, storage or network and
  returns the campaign to show, or each campaign's reason not to: stale set, unusable, inactive,
  no trigger, limits, device conditions, server conditions, holdout, priority, text and images
- **Checked again after waiting.** A campaign waits while another full screen is up; then the set
  and the counts are read again, so a campaign stopped, paused or ended meanwhile is not shown
- **Versions resolved from what each build contains.** A campaign's `app_version` is never written by
  hand: the server resolves the features the campaign requires into, per platform, a lowest version
  `min` and the versions to leave out `exclude` (`{ "ios": { "min": "3.3.0", "exclude": ["3.4.0"] } }`).
  The device only checks its version against that range, and a platform with no range is not shown.
  A campaign whose `app_version` is missing or not in this form is rejected as `invalid`
- **Typed events.** Event values keep their types, so `count gte 3` matches `3`, and a number sent as
  the string `"3"` is reported as `type_mismatch` instead of silently never matching
- **A holdout for every campaign, measured on both sides.** Each campaign has a `layer` and a
  `holdout` range `[from, to)` of that layer's 1000 buckets (or `null` for none). The person's bucket is
  `floor(hash32("<project>:<id>:<layer>:layer") × 1000 / 2³²)`, the same bucket config experiments use,
  and the side never changes once decided. Both sides record `campaign_eligible(side)`, so the two
  groups are comparable, with the chance of that side (`propensity`, the range width ÷ 1000) and the
  set's version (`policy_version`). When the set's policy has `global_holdout: true`, a person whose
  bucket in layer `global` is in `[0, 50)` is shown no campaign (outcome `global_holdout`) and records
  no `campaign_eligible`. Your own devices are never in it
- **Values from config experiments.** A text or string in `show.values` may be
  `{ "param": "<key>" }`: the value is read from the config through `params:`
  (`CampaignParams.config()` in `CampaignAppGrowStack` reads `RemoteConfigValues.current`). A key with no value
  skips the campaign like a missing text. When the campaign is shown, each key it read is exposed, so
  the config records `experiment_exposed` with `surface: screen`. Campaigns have no variants of their own
- **Segments.** An audience can name a segment the server computed: `{ "segment": "power_free" }`
  matches a person in it, `{ "segment": "power_free", "not": true }` one who is not. Pass the person's
  segments with `segments:`; they are read on every decision
- **Remote screens.** A campaign of type `screen` (in the set's `screen_campaigns`) names the app's
  `placements` and one `screen`: an id of the set's `screens`, or `{ "param": "<key>" }` to let a config
  experiment pick it. `decideScreen(placement:facts:)` runs the same order as events (active, limits,
  audience with the placement's facts and segments, holdout, priority) and answers the screen, the
  holdout or nothing; report `screenShown(_:)` (which exposes the key) and `screenFinished(_:purchased:)`.
  The set's `screens` and `pricing.tiers` are read as `CampaignSet.screens` and `priceTiers`.
  `CampaignRuntime` does all of this from the tap ([Screens](screens.md#campaign-runtime))
- **Screens after an event.** A `screen` campaign whose `placements` is `["on_event"]` has `triggers` and is decided
  with the events, in the set's order, together with `review_ask` and `survey`; one campaign wins per event. A trigger
  can count (`"count": { "within_days": 7, "eq": 3 }`, this event included) and wait (`delay_seconds`, up to 30). An
  audience can read `event_count` and `days_since_event`. The engine keeps the counts on the device, per event and
  `where`, for 90 days; a count the device cannot know yet skips the campaign as `count_not_ready`, reported once per
  campaign. During the delay, a new `screen_viewed` screen or going to the background drops it as `moved_on`. The
  chosen screen goes to `presentScreen`, which `CampaignRuntime` sets
- **Visits.** The engine sends `session_started` (`cold`, `session_number`, `minutes_since_last`) at launch and when the
  app comes back after 30 minutes or more in the background; on iOS it watches the app itself, elsewhere call
  `enteredBackground()` and `enteredForeground()`. A trigger can name `session_started`. A new visit starts
  `max_per_session` again
- **Product limits.** The set's `policy` has `max_per_session`, `max_per_day` and `min_minutes_between` (10 by default,
  measured from `CampaignHistory.lastPopupAt`). They hold back what the SDK opens: campaigns decided from events and
  the placements after a declined paywall. Placements the person opens are not held back, but a full screen, sheet,
  modal or paywall they show sets the time `min_minutes_between` counts from; the offer after a declined paywall
  counts from the popup before that paywall. When one of the three stops a campaign
  this device has not shown yet, and the conditions the device can answer match, `campaign_skipped`
  (`limited_max_per_session`, `limited_max_per_day` or `limited_min_minutes_between`) is recorded once per campaign.
  A campaign that needs a server fact is not reported
- **Signed sets.** The set is checked with the `signingKeys` of the `CampaignSetFetching` (Ed25519, two at
  most; the connector returns the ones given to `AppGrowStack`). A set whose `signature` does not match is
  not used and `campaign_rejected(_set, bad_signature)` is recorded
- **Fails closed.** The set on hand decides at once while the next one is fetched, and offline it is
  used within `cache_hours` (72 by default). Without a usable set, a placement waits up to one
  second for the first fetch of the launch and then shows nothing; an event waits for that fetch to
  end. An unreadable set keeps the previous one. An unknown placement, action, fact, operator,
  target or a wrong type skips that campaign and is reported once as `campaign_rejected`
- **Measurement goes through your analytics.** The SDK hands `campaign_*`, `app_updated` and
  `link_opened` to a closure and never sends anything itself
- **Works on its own.** `BundledCampaignSetFetcher` reads a set JSON shipped in the app bundle. Any
  `CampaignSetFetching` can fetch it from elsewhere instead
- **No dependencies.** Foundation, Observation and CryptoKit; SwiftUI only in `CampaignSwiftUI`, WebKit only in `CampaignWebKit`

### Types

| Type | Placement (kind) | Action | Notes |
|---|---|---|---|
| `trial_offer` | `CampaignTemplate.TrialOffer` (modal) | `.startTrial(_:)` | The app owns the card and the trial |
| `review_ask` | `CampaignTemplate.ReviewAsk` (system) | `.requestReview(_:)` | Always `completed`; `max_per_app_version: 1` |
| `cross_promo` | `CampaignTemplate.CrossPromo` (modal) | `.openStorePage(providerToken:open:)` | Opens the App Store page of the set's `targets[target]` and records `link_opened(kind=store_page)` |

A `system` placement (`review_ask`) has no view: when it is shown, its action runs at once.

## Quick Start

Build the engine with the placements, facts and actions your app registers:

```swift
import CampaignCore

let campaigns = CampaignEngine(
    fetcher: BundledCampaignSetFetcher(resource: "campaigns"),   // the set shipped in the app
    context: CampaignContext(appVersion: version, build: build, channel: channel, lang: lang, region: region),
    person: { people.personID },          // a stable id for the person (the install id until you have one)
    isInternalDevice: { debug.isInternalDevice },
    placements: [CampaignTemplate.TrialOffer.self, CampaignTemplate.ReviewAsk.self],
    facts: [
        .device("is_premium", .bool) { .bool(premium.isPremium) },
        .server("trial_eligible", .bool) { try await .bool(trial.isEligible()) },
    ],
    actions: [
        .startTrial { request in await trialFlow.start(from: request.trigger) },
        .requestReview { await review.requestSystemPrompt() },
    ],
    record: { event in analytics.track(event.name, event.parameters) },
    isBusy: { router.hasFullScreen }
)
```

Refresh it, feed it events, and present the placement with your own view:

```swift
import CampaignSwiftUI

RootView()
    .campaignPlacement(CampaignTemplate.TrialOffer.self, in: campaigns) { offer in
        TrialOfferCard(values: offer.values, onPrimary: offer.tap, onClose: { offer.dismiss(.secondary) })
    }
    .task { await campaigns.refresh() }   // and again on return to the foreground

campaigns.observe("paywall_closed", ["result": "continue_free", "source": "habit_limit"])
campaigns.observe("exchange_completed", ["count": 3])   // an Int, not "3"
```

Fire each event once in your analytics, and let the engine hear it as one more destination with the
types intact (this package does not depend on any analytics package):

```swift
struct CampaignAnalyticsTap: AnalyticsClient {
    let campaigns: any CampaignEventObserving
    func track(_ name: String, _ parameters: [String: Any]) {
        campaigns.observe(name, parameters.compactMapValues(CampaignValue.init(any:)))
    }
}
```

In your app's tests, check the registration against `campaigns/manifest.json`:

```swift
try CampaignManifest.verify(campaigns.registry, against: manifestURL)
```

### Connecting to a server

This feature works on its own. To connect it to an AppGrowStack server, add the matching connector product from [AppGrowStack connectors](appgrowstack.md) instead of wiring a server here.

## API

Main types.

| Type | What it is |
|---|---|
| `CampaignEngine` | Fetches the set, hears events, decides, waits until the screen is free, and hands the app a `CampaignPresentation` |
| `CampaignPlacement` | A place in your app that can show a campaign. Your view gets a `CampaignOffer` with typed values and tap and close calls |
| `CampaignTemplate` | The ready-made placements of the campaign types |
| `CampaignAction` | An action a campaign's `on_tap` can name; registered with the engine |
| `CampaignSetFetching` | Where sets come from: `BundledCampaignSetFetcher` (shipped in the app) or a connector |
| `CampaignStorage`, `CampaignClock`, `CampaignImagePrefetching` | Ports for storage (`FileCampaignStorage`), time and images (`URLSessionImagePrefetcher`) |
| `CampaignEventObserving` | The port your analytics feeds, so the engine hears your events |
| `CampaignManifest` | Your `campaigns/manifest.json`, checked against what the app registered |
| `CampaignContext`, `CampaignEvent` | The build and device values conditions read, and the measurements the engine hands to your analytics |
| `.campaignPlacement(_:in:style:isBusy:content:)` (`CampaignSwiftUI`) | Shows a placement in SwiftUI |
| `CampaignTesting` | `FakeCampaignSetFetcher`, `FakeCampaignClock`, `InMemoryCampaignStorage`, `CampaignEventRecorder` and `FakeImagePrefetcher` |
