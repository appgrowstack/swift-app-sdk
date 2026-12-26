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
- **One place for the signing keys.** `signingKeys:` takes the Ed25519 public keys of the sets, at most two while a key is
  being replaced. The campaigns, the paywalls, the config and the media catalog all check with them. They are not
  secrets. On `.production` an empty list stops a debug build, and a release build records
  `sdk_misconfigured(reason: signing_keys_missing)` once per launch from `stack.remoteScreenHost`. Pass `[]` only for `.staging` and `.local`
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

- **The person's values, in one read.** `stack.me.refresh()` reads the segments, the price tier, the entitlement
  and the offer windows together (`GET /v1/people/me`), when any of them was read more than 15 minutes ago or never.
  Calls at the same time share one request. A value the server could not read keeps the previous one and its time,
  and is read again at the next call. `stack.me.saved` has every value with the time it was read, kept in
  `UserDefaults`. `stack.segments` is what the config and the campaigns read, and `stack.priceTier` is the person's
  step of the price ladder, with `stack.priceExperiment` when a price experiment set it. The entitlement and the
  offer windows go to `stack.purchases(…)` and `stack.offerWindows()`. The answer to a purchase or to a started
  window applies at once, and a read that began before it cannot undo it. When a paywall showing the person's tier
  opens, the campaign runtime calls `stack.exposePriceTier()`, which records `experiment_exposed`
  (`key: pricing.tier`, `surface: price`) once per launch
- **Who the price is decided for.** Every read carries `AppGrowStack-Assignment: <source>:<id>` and
  `AppGrowStack-Storefront` (alpha-2), because the server keeps the tier it decides for 30 days. `AppGrowStack`
  takes them once: `assignment:` has no default, and `.resolve(installID:)` of `ConfigAppGrowStack` gives the same id
  as the config. `storefront:` is the App Store's country by default. The read waits for both
- **Placements.** Placements go through the `CampaignRuntime` that `stack.campaignRuntime(campaigns:host:)`
  makes (see [Screens](screens.md#campaign-runtime)). The connector hands it the person's price tier, the
  assignment source, the storefront and `stack.me.refresh`, and on `sandbox` builds the campaigns of a preview link

### Connectors

| Product | Feature | What it adds |
|---|---|---|
| `AppGrowStackCore` | none | `AppGrowStack` (its `firstSeenAt` defaults to `AppGrowStack.installedAt()`, the creation date of the app's Library folder), `AppGrowStack.publicKey(bundle:)`, `AppGrowStackApp`, `AppGrowStackServer`, `stack.segments`, `stack.priceTier`, `stack.priceExperiment`, `stack.me`, `stack.configContext`, `stack.startConfig(…)` (makes the config and installs it as `RemoteConfigValues.current`) and `stack.exposePriceTier()` |
| `LinksAppGrowStack` | Links | `stack.attributionResolver()`: the install's source decided on the server (`POST /v1/links/attributions`). `stack.attributionReporter()`: the `AttributionReporter` with the stack's install id, version and `firstSeenAt`, or `nil` on sandbox builds |
| `MediaAppGrowStack` | Media | `stack.startMedia(...)`: the `MediaLibrary` that reads the catalog (`GET /v1/media/catalogs/:key` with the ETag, the environment and the `AppGrowStack-Country` answer header), downloads public files from the catalog's `base_url` and premium files with signed URLs (`POST /v1/media/private-urls` with the user token in `AppGrowStack-User`). Catalogs whose signature does not match `stack.signingKeys` are dropped |
| `SetupAppGrowStack` | Analytics, campaigns, links, session records | `AppGrowStackSetup`: the stack, the session record, the recording and the attribution reporter in one value. `AppGrowStackEventTap`, `CampaignAnalyticsEvent`, `RemoteScreenAnalyticsEvent` and `LinkAnalyticsEvent`. The tap passes `link_opened` with `kind` `app` or `deferred` to the campaigns |
| `NoticesAppGrowStack` | Notices | `stack.noticeSource()`: the notices for this install in its language, platform and app version (`GET /v1/notices`), and marking them as read (`POST /v1/notices/read`) |
| `SupportAppGrowStack` | Support | `stack.supportTransport(uid:tokens:)`: requests with screenshots, the install's own requests and replies (owner token in the Keychain) and help articles on the server. `stack.supportContext(isPremium:sessionID:)`: the context with the stack's recent events and campaigns shown |
| `CampaignAppGrowStack` | Campaigns | `stack.campaignSource(fallback:)`: the set fetched from the server (ETag, 304), the bundled set until the first fetch succeeds. `stack.bundledCampaignSource()`: that bundled set, read from `appgrowstack-campaigns.json` in the app. It checks the signature and puts the screens of the file in the screen store, so the first launch without a connection shows the same screens. For a file in a folder, pass `AppGrowStack.bundledCampaigns(.main, subdirectory: "…")`. `CampaignParams.config()`: a campaign's `{ "param": … }` values read from `RemoteConfigValues.current`. `stack.campaignRuntime(campaigns:host:facts:)`: the `CampaignRuntime` with the Offering of the person's price tier (the default tier in the EU and the UK and with `install_id`). `stack.campaignPricing`: that pricing alone. `stack.remoteScreenHost(…)` and `stack.screenBundles()`: bundles fetched by sha256 (`GET /v1/screens/bundles/:public_key/:sha256`) |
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
    fetcher: stack.campaignSource(fallback: stack.bundledCampaignSource()),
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
import AppGrowStackCore
import ConfigAppGrowStack
import ConfigCore

let config = stack.startConfig(                  // also installs RemoteConfigValues.current
    source: stack.configSource(fallback: BundledConfigSetSource(resource: "config")),
    bundled: .bundled("config"),
    assignment: await stack.configAssignment(),   // appTransactionID, else the install id
    record: { event in analytics.track(event.name, event.parameters) }
)

Task { await stack.me.refresh() }
```

```swift
import CampaignAppGrowStack
import CampaignWebKit

@MainActor let host = stack.remoteScreenHost(purchases: purchases,
                                             record: { event in analytics.track(event.name, event.props) })
@MainActor let runtime = stack.campaignRuntime(campaigns: campaigns, host: host)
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

Screens whose contents are composed for each person need the user token your server issues. The host sends it in
`AppGrowStack-User` to `POST /v1/ai/surfaces`, and to `POST /v1/ai/calls/:call/feedback` when the person reports the
contents. The contents are kept for the person adopted with `stack.adopt(_:)`. Without `userToken:` or an adopted person
those screens show their fixed contents.

```swift
@MainActor let host = stack.remoteScreenHost(purchases: purchases,
                                             userToken: { try? await session.userToken() },
                                             record: { event in analytics.track(event.name, event.props) })
await runtime.prepareSurface("week_review", source: "home")
```

`stack.talk(userToken:)` in `TalkAppGrowStack` uses the same token and endpoints for [Talk](talk.md).

When the person signs out, switch the app's session and its own values first, then tell the connector. `forgetPerson()`
forgets only the person: the price, the first launch and the assignments stay.

```swift
try await store.signOut()
stack.forgetPerson()
```

When another person signs in, call `stack.adopt(_:)` after the new session is in place. Calling `adopt` first can ask for
the next person's contents with the user token of the person before. Both calls remove the contents kept for the person
before, close the open screens that have a `surface`, and compose the cards on screen again. Adopting the same person
again changes nothing.

## API

Main types.

| Type | What it is |
|---|---|
| `AppGrowStack` | The one value every connector reads: public key, environment, install id, app, device hash, segments, price tier and `activity` |
| `AppGrowStackServer`, `AppGrowStackApp` | Which server to talk to, and the build the connectors describe |
| `AppGrowStackStorage`, `AppGrowStackDeviceStore`, `AppGrowStackMeStore` | What is kept between launches. `Memory…` versions are for tests and previews |
| `AppGrowStackHTTP` | Sends the connectors' requests (`URLSessionAppGrowStackHTTP` by default); pass a fake in tests |
| `AppGrowStackAnswer` | How every connector reads a response status |
| `AppGrowStackAssignment`, `AppGrowStackStorefront` | The id variants are assigned by, and the storefront sent when the person's values are read |
| `AppGrowStackMe`, `AppGrowStackMeSaved` | Reads the person's segments, price tier, entitlement and offer windows in one request, and the saved values |
| `AppGrowStackPriceExperiment` | The person's price experiment (`experiment`, `variant`, `layer`, `propensity`) |
| Connector types | `AppGrowStackCampaignSetFetcher`, `AppGrowStackConfigSetSource`, `AppGrowStackAttributionResolver`, `AppGrowStackNotificationOpenReporter`, `AppGrowStackSessionSink`, `AppGrowStackReplaySink`, `AppGrowStackLiveConnector`, `AppGrowStackSupportTransport` and `AppGrowStackScreenBundleFetcher`, each made by the `stack.…` call in the table above |
