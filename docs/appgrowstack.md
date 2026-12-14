# AppGrowStack connectors

Connect the SDK's features to an AppGrowStack server, adding only the connectors of the features you use.

[Japanese](appgrowstack.ja.md)

Each feature of the SDK works on its own. The connectors add the parts that talk to the
AppGrowStack server: one `AppGrowStack` value, and one connector product per feature.

## Features

- **One value to connect.** `AppGrowStack` takes the public key, the environment and the install id
  once. Every connector reads them from it, so no feature is handed a key or a URL
- **One connector per feature.** Add the connector product of each feature you use, next to the feature's own products
- **One setup for the usual wiring.** `AppGrowStackSetup` (`SetupAppGrowStack`) makes the stack from the public key in
  `Info.plist` (`APPGROWSTACK_PUBLIC_KEY`, ignored unless it starts with `pk_`), the session record and its recording, and the
  attribution reporter (not on sandbox builds). Its `tap` passes the app's events to the campaigns, `stack.activity` and the
  session record. `campaignRecord(_:)` and `remoteScreenRecord(_:)` turn the SDK's events into `AnalyticsEvent`s and remember the
  campaigns shown in `stack.activity`. `start()` starts the recording and the attribution once. `links(routes:track:)` makes the `AppLinks` that shares the attribution reporter: the server's destination goes to it, and `links.campaignFacts` gives the campaigns the link values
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
  set it. When a paywall showing that tier opens, the campaign runtime calls `stack.exposePriceTier()`,
  which records `experiment_exposed` (`key: pricing.tier`, `surface: price`) once per launch. The request carries the public key and
  `AppGrowStack-Install`; with `assignment:` also `AppGrowStack-Assignment: <source>:<id>`, and with
  `storefront:` (alpha-2 or the App Store's alpha-3) `AppGrowStack-Storefront` as alpha-2
- **Placements.** Placements go through the `CampaignRuntime` that `stack.campaignRuntime(campaigns:host:assignment:)`
  makes (see [Screens](screens.md#campaign-runtime)). The connector hands it the person's price tier, the
  assignment source, the storefront and `stack.refreshSegments`, and on `sandbox` builds the campaigns of a preview link

### Connectors

| Product | Feature | What it adds |
|---|---|---|
| `AppGrowStackCore` | none | `AppGrowStack` (its `firstSeenAt` defaults to `AppGrowStack.installedAt()`, the creation date of the app's Library folder), `AppGrowStack.publicKey(bundle:)`, `AppGrowStackApp`, `AppGrowStackServer`, `stack.segments`, `stack.priceTier`, `stack.priceExperiment`, `stack.refreshSegments(force:)`, `stack.configContext`, `stack.startConfig(…)` (makes the config and installs it as `RemoteConfigValues.current`) and `stack.exposePriceTier()` |
| `LinksAppGrowStack` | Links | `stack.attributionResolver()`: the install's source decided on the server (`POST /v1/links/attributions`). `stack.attributionReporter()`: the `AttributionReporter` with the stack's install id, version and `firstSeenAt`, or `nil` on sandbox builds |
| `MediaAppGrowStack` | Media | `stack.startMedia(...)`: the `MediaLibrary` that reads the catalog (`GET /v1/media/catalogs/:key` with the ETag, the environment and the `AppGrowStack-Country` answer header), downloads public files from the catalog's `base_url` and premium files with signed URLs (`POST /v1/media/private-urls` with the user token in `AppGrowStack-User`). Pass `publicKeys:` to drop catalogs whose signature does not match |
| `SetupAppGrowStack` | Analytics, campaigns, links, session records | `AppGrowStackSetup`: the stack, the session record, the recording and the attribution reporter in one value. `AppGrowStackEventTap`, `CampaignAnalyticsEvent`, `RemoteScreenAnalyticsEvent` and `LinkAnalyticsEvent`. The tap passes `link_opened` with `kind` `app` or `deferred` to the campaigns |
| `NoticesAppGrowStack` | Notices | `stack.noticeSource()`: the notices for this install in its language, platform and app version (`GET /v1/notices`), and marking them as read (`POST /v1/notices/read`) |
| `SupportAppGrowStack` | Support | `stack.supportTransport(uid:tokens:)`: requests with screenshots, the install's own requests and replies (owner token in the Keychain) and help articles on the server. `stack.supportContext(isPremium:sessionID:)`: the context with the stack's recent events and campaigns shown |
| `CampaignAppGrowStack` | Campaigns | `stack.campaignSource(fallback:)`: the set fetched from the server (ETag, 304), the bundled set until the first fetch succeeds. `CampaignParams.config()`: a campaign's `{ "param": … }` values read from `RemoteConfigValues.current`. `stack.campaignRuntime(campaigns:host:assignment:facts:storefront:)`: the `CampaignRuntime` with the Offering of the person's price tier (the default tier in the EU and the UK and with `install_id`). `stack.campaignPricing(assignment:storefront:)`: that pricing alone. `stack.remoteScreenHost(…)` and `stack.screenBundles()`: bundles fetched by sha256 (`GET /v1/screens/bundles/:public_key/:sha256`) |
| `NotificationsAppGrowStack` | Notifications | `stack.notificationOpenReporter()`: tells the server a delivery was opened (`POST /v1/notify/opened`). Hand `report(sendID:)` to `NotificationCenterDelegate(reportOpened:)` |
| `SessionsAppGrowStack` | Session records | `stack.sessionSink()`: the `SessionSink` that sends the light record's batches (`POST /v1/sessions/batches`) and hands back the server's replay decision, kept properties, upload token and live offer. `stack.sessionReplaySink()`: the recording's segments (`PUT /v1/sessions/:session_id/segments/:seq`). `stack.sessionDiagnosticSink()`: MetricKit's diagnostics with their call stack trees, for `SessionDiagnosticOutbox(sink:)` (`POST /v1/sessions/diagnostics`). `stack.sessionLiveConnector()`: the live view's WebSocket. `AppGrowStack.sessionEventProps(sessions)`: `session_id` and `screen` for each analytics event (`AnalyticsBatchSink(extraProps:)`), so the server joins events to sessions |
| `ConfigAppGrowStack` | Remote config | `stack.configSource(fallback:)` and `stack.configAssignment()`: the config set fetched from the server (ETag, 304), the bundled set until the first fetch succeeds |

## Quick Start

```swift
import AnalyticsCore
import AppLinks
import CampaignCore
import SetupAppGrowStack

@MainActor let setup = AppGrowStackSetup(
    installID: installID,                 // the id your analytics uses for this install
    uid: { auth.uid },
    noCaptureScreens: ["support"]
)
let stack = setup.stack                   // nil when Info.plist has no APPGROWSTACK_PUBLIC_KEY

let analytics = MultiplexAnalytics([sink, setup.tap])
let links = setup.links(                  // before start(), so the first answer can wait for the paste button
    routes: AppRoutes(webDomain: "example.com", file: try AppRoutesFile()),
    track: analytics.track
)
let campaigns = CampaignEngine(
    fetcher: fetcher,
    context: campaignContext,
    person: { installID },
    deviceFacts: { links.campaignFacts },  // acq_*, last_link_* and days_since_link_open
    placements: [],
    record: setup.campaignRecord(analytics.track)
)
setup.connect(campaigns)
setup.start()                             // recording and attribution, once
links.handle(url: url)                    // every URL the app opens (also tells the attribution)
Task { await setup.refresh() }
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
import CampaignAppGrowStack
import CampaignWebKit

@MainActor let host = stack.remoteScreenHost(purchasing: purchases,
                                             record: { event in analytics.track(event.name, event.props) })
let assignment = await stack.configAssignment()
@MainActor let runtime = stack.campaignRuntime(campaigns: campaigns, host: host,
                                               assignment: AppGrowStackAssignment(source: assignment.source.rawValue, id: assignment.id))
runtime.facts.provide("habit_name") { .string(habits.current.name) }
Task { await runtime.refresh() }

let tappedAt = ContinuousClock.now
Task {
    if await runtime.register("locked_feature", source: "limit", tappedAt: tappedAt) == .skipped { showBuiltInPaywall() }
}
```

Hold the screen while the button that opens it is visible. The campaign is only peeked: nothing is recorded or
counted until `register` shows it. The page stays held after it is closed, so the next tap shows it at once.

```swift
await runtime.visible("locked_feature", source: "limit")
```

## API

Main types.

| Type | What it is |
|---|---|
| `AppGrowStack` | The one value every connector reads: public key, environment, install id, app, device hash, segments, price tier and `activity` |
| `AppGrowStackServer`, `AppGrowStackApp` | Which server to talk to, and the build the connectors describe |
| `AppGrowStackStorage`, `AppGrowStackDeviceStore`, `AppGrowStackSegmentStore` | What is kept between launches. `Memory…` versions are for tests and previews |
| `AppGrowStackHTTP` | Sends the connectors' requests (`URLSessionAppGrowStackHTTP` by default); pass a fake in tests |
| `AppGrowStackAnswer` | How every connector reads a response status |
| `AppGrowStackAssignment`, `AppGrowStackStorefront` | The id variants are assigned by, and the storefront sent with segment requests |
| `AppGrowStackPriceExperiment` | The person's price experiment (`experiment`, `variant`, `layer`, `propensity`) |
| Connector types | `AppGrowStackCampaignSetFetcher`, `AppGrowStackConfigSetSource`, `AppGrowStackAttributionResolver`, `AppGrowStackNotificationOpenReporter`, `AppGrowStackSessionSink`, `AppGrowStackReplaySink`, `AppGrowStackLiveConnector`, `AppGrowStackSupportTransport` and `AppGrowStackScreenBundleFetcher`, each made by the `stack.…` call in the table above |
