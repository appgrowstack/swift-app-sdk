# AppGrowStack connectors

Connect the SDK's features to an AppGrowStack server, adding only the connectors of the features you use.

[Japanese](appgrowstack.ja.md)

Each feature of the SDK works on its own. The connectors add the parts that talk to the
AppGrowStack server: one `AppGrowStack` value, and one connector product per feature.

## Features

- **One value to connect.** `AppGrowStack` takes the public key, the environment and the install id
  once. Every connector reads them from it, so no feature is handed a key or a URL
- **One connector per feature.** Add the connector product of each feature you use, next to the feature's own products
- **Shared context.** The install id is lowercased in one place, the first-seen date is the earliest
  one known (kept in `UserDefaults` by default), and recent events and campaigns shown are kept in
  `stack.activity` for the support connector
- **Environments.** `.production`, `.staging` and `.local(URL)`. Every request carries the public key
  and the `AppGrowStack-Client` header
- **The owner's own devices.** Every request also carries `AppGrowStack-Device` (`stack.deviceHash`)
  and `AppGrowStack-Install` (the install id), so appgrowstack can count only real users and keep the
  owner's own devices out of the numbers. The device id is a random id made once and kept in the
  Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synced to iCloud), so it stays the
  same when the app is deleted and installed again and when a new account is made. Only
  `sha256(public key + ":" + device id)` is sent; the raw id never leaves the device. The owner marks a
  device once by opening the owner link from the appgrowstack console
  (`https://<your domain>/app/owner-claim/<token>`) on that device. The app receives it as a universal
  link and passes it to `stack.claimOwner(url)`, which sends the token once and returns `true` when the
  server took it. `AppGrowStack.ownerClaimToken(in:)` tells an owner link from the app's own links. If the Keychain cannot be used, the id is kept in `UserDefaults` (it then
  changes on reinstall). Tests pass `deviceStore: MemoryAppGrowStackDeviceStore()`
- **One answer table.** `AppGrowStackAnswer` reads every status the same way in every connector:
  2xx is done, 401, 403, 408, 429 and 5xx are sent again later, and any other 4xx is dropped

- **Segments.** `stack.refreshSegments()` reads the person's segments (`GET /v1/people/me/segments`)
  when the saved ones are over an hour old, and keeps them in `UserDefaults`; a failure keeps the saved
  ones. `stack.segments` is what the config and the campaigns read, and `stack.priceTier` is the person's
  step of the price ladder from the same answer, with `stack.priceExperiment` when a price experiment
  set it. When a paywall showing that tier opens, `ScreensAppGrowStack` calls `stack.exposePriceTier()`,
  which records `experiment_exposed` (`key: pricing.tier`, `surface: price`) once per launch. The request carries the public key and
  `AppGrowStack-Install`; with `assignment:` also `AppGrowStack-Assignment: <source>:<id>`, and with
  `storefront:` (alpha-2 or the App Store's alpha-3) `AppGrowStack-Storefront` as alpha-2
- **Placements.** `stack.register(placement:source:facts:tappedAt:factsMs:completion:)` marks a place where a remote screen may be
  shown and answers `purchased`, `closed` or `skipped`. Without `ScreensAppGrowStack` it is always
  `skipped`, so the app shows its own screen. `source` is what opened the paywall (the catalog's
  `PaywallSource`, such as `limit` or `settings`) and goes into every `paywall_*` record; without it the
  placement is used. Several sources may share one placement. `tappedAt` is `ContinuousClock.now` taken when the
  person tapped, and `factsMs` the milliseconds the app spent reading the facts; both go into `campaign_presented`.
  Without `tappedAt` the time is counted from `register`

### Connectors

| Product | Feature | What it adds |
|---|---|---|
| `AppGrowStackCore` | none | `AppGrowStack`, `AppGrowStackApp`, `AppGrowStackServer`, `stack.segments`, `stack.priceTier`, `stack.priceExperiment`, `stack.refreshSegments(force:)`, `stack.register(placement:source:facts:completion:)`, `stack.configContext`, `stack.startConfig(…)` (makes the config and installs it as `RemoteConfigValues.current`) and `stack.exposePriceTier()` |
| `LinksAppGrowStack` | Links | `stack.attributionResolver()`: the install's source decided on the server (`POST /v1/links/attributions`) |
| `NoticesAppGrowStack` | Notices | `stack.noticeSource()`: the notices for this install in its language, platform and app version (`GET /v1/notices`), and marking them as read (`POST /v1/notices/read`) |
| `SupportAppGrowStack` | Support | `stack.supportTransport(uid:tokens:)`: requests with screenshots, the install's own requests and replies (owner token in the Keychain) and help articles on the server. `stack.supportContext(isPremium:sessionID:)`: the context with the stack's recent events and campaigns shown |
| `CampaignAppGrowStack` | Campaigns | `stack.campaignSource(fallback:)`: the set fetched from the server (ETag, 304), the bundled set until the first fetch succeeds. `CampaignParams.config()`: a campaign's `{ "param": … }` values read from `RemoteConfigValues.current` |
| `ScreensAppGrowStack` | Remote screens | `stack.useRemoteScreens(campaigns:host:assignment:)`: answers `register` with the `screen` campaigns' choice, opened in a `RemoteScreenHost` with the Offering of the person's price tier (the default tier in the EU and the UK and with `install_id`). `stack.screenBundles()`: bundles fetched by sha256 (`GET /v1/screens/bundles/:public_key/:sha256`) |
| `NotificationsAppGrowStack` | Notifications | `stack.notificationOpenReporter()`: tells the server a delivery was opened (`POST /v1/notify/opened`). Hand `report(sendID:)` to `NotificationCenterDelegate(reportOpened:)` |
| `SessionsAppGrowStack` | Session records | `stack.sessionSink()`: the `SessionSink` that sends the light record's batches (`POST /v1/sessions/batches`) and hands back the server's replay decision, kept properties, upload token and live offer. `stack.sessionReplaySink()`: the recording's segments (`PUT /v1/sessions/:session_id/segments/:seq`). `stack.sessionDiagnosticSink()`: MetricKit's diagnostics with their call stack trees, for `SessionDiagnosticOutbox(sink:)` (`POST /v1/sessions/diagnostics`). `stack.sessionLiveConnector()`: the live view's WebSocket. `AppGrowStack.sessionEventProps(sessions)`: `session_id` and `screen` for each analytics event (`AnalyticsBatchSink(extraProps:)`), so the server joins events to sessions |
| `ConfigAppGrowStack` | Remote config | `stack.configSource(fallback:)` and `stack.configAssignment()`: the config set fetched from the server (ETag, 304), the bundled set until the first fetch succeeds |

## Quick Start

```swift
import AppGrowStackCore
import AppLinks
import LinksAppGrowStack

let stack = AppGrowStack(
    publicKey: "pk_…",
    server: .production,
    installID: installID,                 // the id your analytics uses for this install
    app: .current()
)

@MainActor let attribution = AttributionReporter(
    installID: stack.installID,
    appVersion: stack.app.version,
    resolver: stack.attributionResolver(),
    firstOpenAt: stack.firstSeenAt
)
```

### Other connectors

```swift
import SupportAppGrowStack
import SupportCore

@MainActor let support = SupportCenter(
    transport: stack.supportTransport(uid: { auth.uid }),
    lang: stack.app.lang,
    context: stack.supportContext(isPremium: { premium.isPremium })
)
```

```swift
import CampaignAppGrowStack
import CampaignCore

let campaigns = CampaignEngine(
    fetcher: stack.campaignSource(fallback: BundledCampaignSetFetcher(resource: "campaigns")),
    context: campaignContext,
    person: stack.person,
    isInternalDevice: stack.isInternalDevice,
    segments: { stack.segments },          // the saved segments, for { "segment": … } in audiences
    params: .config(),                     // { "param": … } values read from RemoteConfigValues.current
    placements: [CampaignTemplate.TrialOffer.self],
    record: { event in analytics.track(event.name, event.parameters) }
)
```

```swift
import ConfigAppGrowStack
import ConfigCore

let config = stack.startConfig(                  // also installs RemoteConfigValues.current
    source: stack.configSource(fallback: BundledConfigSetSource(resource: "config")),
    bundled: .bundled("config"),
    assignment: await stack.configAssignment(),   // appTransactionID, else the install id
    record: { event in analytics.track(event.name, event.parameters) }
)

Task { await stack.refreshSegments(assignment: AppGrowStackAssignment(source: "app_transaction", id: transactionID), storefront: "JPN") }
```

```swift
import ScreensAppGrowStack
import ScreensWebKit

@MainActor let host = stack.remoteScreenHost(purchasing: purchases,
                                             record: { event in analytics.track(event.name, event.props) })
let assignment = await stack.configAssignment()
@MainActor let screens = stack.useRemoteScreens(campaigns: campaigns, host: host,
                                                assignment: AppGrowStackAssignment(source: assignment.source.rawValue, id: assignment.id))
Task { await screens.refresh() }

let tappedAt = ContinuousClock.now
stack.register(placement: "locked_feature", source: "limit", facts: ["habit_name": .string(habit.name)], tappedAt: tappedAt,
               factsMs: factsMs) { result in
    if result == .skipped { showBuiltInPaywall() }
}
```

Hold the screen while the button that opens it is visible. The campaign is only peeked: nothing is recorded or
counted until `register` shows it. The page stays held after it is closed, so the next tap shows it at once.

```swift
await screens.visible("locked_feature", source: "limit", facts: ["habit_name": .string(habit.name)])
```

## API

Main types.

| Type | What it is |
|---|---|
| `AppGrowStack` | The one value every connector reads: public key, environment, install id, app, device hash, segments, price tier, `activity` and `register(placement:source:facts:tappedAt:factsMs:completion:)` |
| `AppGrowStackServer`, `AppGrowStackApp` | Which server to talk to, and the build the connectors describe |
| `AppGrowStackStorage`, `AppGrowStackDeviceStore`, `AppGrowStackSegmentStore` | What is kept between launches. `Memory…` versions are for tests and previews |
| `AppGrowStackHTTP` | Sends the connectors' requests (`URLSessionAppGrowStackHTTP` by default); pass a fake in tests |
| `AppGrowStackAnswer` | How every connector reads a response status |
| `AppGrowStackAssignment`, `AppGrowStackStorefront` | The id variants are assigned by, and the storefront sent with segment requests |
| `AppGrowStackPriceExperiment` | The person's price experiment (`experiment`, `variant`, `layer`, `propensity`) |
| `AppGrowStackPlacementResult`, `AppGrowStackFact`, `AppGrowStackTap` | What `register` answers, the facts a placement passes to a remote screen, and the time since the tap a placement handler gets |
| Connector types | `AppGrowStackCampaignSetFetcher`, `AppGrowStackConfigSetSource`, `AppGrowStackAttributionResolver`, `AppGrowStackNotificationOpenReporter`, `AppGrowStackSessionSink`, `AppGrowStackReplaySink`, `AppGrowStackLiveConnector`, `AppGrowStackSupportTransport` and `AppGrowStackRemoteScreens`, each made by the `stack.…` call in the table above |
