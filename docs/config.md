# Config

Change typed values in your app without shipping a new build, vary them by device values, and split
them into variants to compare, all decided on the device.

## Features

- **Typed reads.** `bool`, `int`, `double`, `string` and `json` (or `decode` into your own type) by
  key, always with your app's default. A key that is missing, has another type or does not fit its
  schema gives the default
- **Fixed for the launch.** The launch uses the set saved earlier, or the bundled one. A newer set
  is fetched and saved for the next launch, so a screen never sees a value change under it
- **Rules on device values.** The first rule whose condition matches (`eq`, `ne`, `in`, `not_in`,
  `gte`, `lte`, `exists`, with `all` / `any`) on `platform`, `app_version`, `build`, `channel`,
  `lang`, `region`, `days_since_first_seen` and your own values
- **Versions resolved from what each build contains.** A rule or an experiment can carry an
  `app_version` that the server resolved from the features it requires: per platform, a lowest version
  `min` and the versions to leave out `exclude`. The device only checks its `platform` and
  `app_version` against it; a platform with no range does not match. A rule needs `when`,
  `app_version` or both; `requires` and `exclude_app_versions` are for the server and ignored here
- **Experiments on the device.** Two to four weighted variants; the same person always gets the same
  variant; your own devices get the first. `config_exposed` is recorded the first time a key in a
  running experiment whose `app_version` fits the device is read in a launch
- **Segments.** A condition can be `{ "segment": "<id>" }` (the person is in it) or
  `{ "segment": "<id>", "not": true }`. The app passes the segments saved before the launch
- **A stable assignment id.** `ConfigAssignment.resolve` uses the App Store's `appTransactionID`
  (kept in the Keychain), else the install id. `config_exposed` carries `assignment_source`
- **Signed sets.** Give the Ed25519 public keys (two at most: the current one and the next) and a
  fetched set is saved and used only when its `signature` matches; otherwise the set on hand stays
  and `config_rejected(_set, bad_signature)` is recorded
- **No dependencies.** Foundation, CryptoKit, StoreKit and Security only

## Quick Start

```swift
import ConfigCore

let config = AppConfig(
    source: BundledConfigSetSource(resource: "config"),   // or a connector that fetches from a server
    bundled: .bundled("config"),                     // config.json in the app bundle
    context: ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja", firstSeenAt: installDate),
    facts: ["is_premium": .bool(isPremium)],
    assignment: await ConfigAssignment.resolve(installID: installID),   // appTransactionID, else the install id
    segments: savedSegments,                         // the person's segments, saved before this launch
    publicKeys: [ConfigSigningKey(id: "k1", base64: signingKey)!],   // checks the set's signature
    record: { event in analytics.track(event.name, event.parameters) }
)

let hard = config.bool("paywall_hard", default: false)
let headline = config.string("paywall_headline", default: "Keep every book")

Task { await config.refresh() }                       // saved for the next launch
```

A set:

```json
{
  "schema_version": 1, "project": "my-app", "version": 3, "published_at": 0,
  "flags": {
    "paywall_headline": { "type": "string", "default": "Keep every book",
      "rules": [{ "when": { "fact": "lang", "eq": "ja" }, "value": "Remember every book you read" }] },
    "paywall_hard": { "type": "bool", "default": false,
      "experiment": { "id": "paywall-hard-vs-soft", "starts_at": "2026-12-01T00:00:00Z", "ends_at": null,
        "metric": { "event": "purchase_completed", "within_hours": 168 },
        "variants": [{ "name": "soft", "weight": 50, "value": false }, { "name": "hard", "weight": 50, "value": true }] } }
  }
}
```

## API

Main types.

| Type | What it is |
|---|---|
| `AppConfig` | Typed values by key, fixed for the launch. Reads return the app's default when a key is missing or has the wrong type |
| `ConfigSetSource` | Where sets come from: `BundledConfigSetSource` (shipped in the app) or a connector |
| `ConfigStorage`, `ConfigAssignmentStore` | What is kept between launches: the last set and its ETag, and the assignment id |
| `ConfigContext` | The device values rules read; add your own through `AppConfig(facts:)` |
| `ConfigEvent`, `ConfigRead`, `ConfigValueSource` | What the SDK hands to your analytics, and where each value came from |
| `ConfigTesting` | `FakeConfigSetSource`, `MemoryConfigStorage`, `MemoryConfigAssignmentStore` and `RecordingConfigSink` |
