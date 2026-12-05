# Campaign

Show the right thing to the right person inside your app without shipping a new build, with the decision made on the device.

[Japanese](campaign.ja.md)

A campaign names one of your app's own screens (a placement), the values to fill it with, the event
that triggers it, who it is for, how often, and who is held out for comparison.

## Features

- **Your screens only.** A campaign can show only placements your app registered and that passed
  review in your binary. No HTML, no downloaded UI, no visual design in the SDK
- **Ready-made types.** `trial_offer`, `review_ask` (the system's rating prompt, nothing in front of
  it), `whats_new` and `cross_promo` come with their default placements and actions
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
- **A holdout for every campaign, measured on both sides.** The side comes from the person id
  (`hash32("<project>:<person>:<id>:holdout")`) and never changes once decided. Both sides record
  `campaign_eligible(side)`, so the two groups are comparable, with the
  chance of that side (`propensity`) and the set's version (`policy_version`). When the set's policy
  has `global_holdout: true`, a person with `hash32("<project>:<person>:global_holdout") / 2³² < 0.05`
  is shown no campaign (outcome `global_holdout`) and records no `campaign_eligible`. Your own devices
  are never in it
- **Two variants of a campaign.** A campaign may list two `variants` (`id`, `values`, optional
  `text_key`); each variant's values are laid over the campaign's and checked like `show`. On the shown
  side, the variant comes from `hash32("<project>:<person>:<id>:variant")` and the weights in the set's
  `allocations` (equal weights when there is none; a weight of 0 is a stopped variant). Your own devices
  get the first variant that is not stopped. `campaign_eligible`, `campaign_shown`, `campaign_tapped`,
  `campaign_dismissed` and `campaign_action_completed` carry `variant`, and `propensity` and
  `policy_version` are then the variant's and the allocation's
- **Segments.** An audience can name a segment the server computed: `{ "segment": "power_free" }`
  matches a person in it, `{ "segment": "power_free", "not": true }` one who is not. Pass the person's
  segments with `segments:`; they are read on every decision
- **Remote screens.** A campaign of type `screen` (in the set's `screen_campaigns`) names the app's `placements` and 1–4 `variants` (one means no experiment), each
  a screen of the set's `screens` with a weight (`"allocation": "auto"` takes the set's `allocations`).
  `decideScreen(placement:facts:)` runs the same order as events (active, limits, audience with the
  placement's facts and segments, holdout, priority) and answers the screen, the holdout or nothing;
  report `screenShown(_:)` and `screenFinished(_:purchased:)`. The set's `screens` and `pricing.tiers`
  are read as `CampaignSet.screens` and `priceTiers`
- **Signed sets.** With `publicKeys:` (Ed25519, two at most), a set whose `signature` does not match is
  not used and `campaign_rejected(_set, bad_signature)` is recorded
- **The assignment source.** With `assignmentSource:` (`app_transaction`, `android_id`, `install_id`),
  `campaign_eligible` carries `assignment_source`
- **Fails closed.** A launch waits for its first fetch before deciding; offline, the set on hand is
  used within `cache_hours` (72 by default), then nothing is shown. An unreadable set keeps the
  previous one. An unknown placement, action, fact, operator, target or a wrong type skips that
  campaign and is reported once as `campaign_rejected`
- **Measurement goes through your analytics.** The SDK hands `campaign_*`, `app_updated` and
  `link_opened` to a closure and never sends anything itself
- **Works on its own.** `BundledCampaignSetFetcher` reads a set JSON shipped in the app bundle. Any
  `CampaignSetFetching` can fetch it from elsewhere instead
- **No dependencies.** Foundation and Observation; SwiftUI only in `CampaignSwiftUI`

### Types

| Type | Placement (kind) | Action | Notes |
|---|---|---|---|
| `trial_offer` | `CampaignTemplate.TrialOffer` (modal) | `.startTrial(_:)` | The app owns the card and the trial |
| `review_ask` | `CampaignTemplate.ReviewAsk` (system) | `.requestReview(_:)` | Always `completed`; `max_per_app_version: 1` |
| `whats_new` | `CampaignTemplate.WhatsNew` (modal) | a link or an app action | Triggered by `app_updated`, which the SDK records on the first launch of a newer version |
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
