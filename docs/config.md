# Config

Change typed values, texts and colors in your app without shipping a new build, vary them by device
values, and compare variants in experiments, all decided on the device.

## Features

- **Typed reads.** `bool`, `int`, `double`, `string`, `json` (or `decode` into your own type), `text`
  and `color` by key, always with your app's default. A key that is missing, has another type or does
  not fit its schema gives the default. Keys are 1–4 parts joined by dots (`paywall.cta`)
- **Texts and colors.** A `text` value has one string per language (`{ "ja": "…", "en": "…" }`); the
  device language is matched in full, then by its first parts (`zh-Hant-TW`, `zh-Hant`, `zh`). A
  language with no string gives the app's default. A `color` value is `#RRGGBB`, `#RRGGBBAA` or
  `{ "light": "#…", "dark": "#…" }`, read as `ConfigColor`
- **Fixed for the launch.** The launch uses the set saved earlier, or the bundled one. A newer set
  is fetched and saved for the next launch, so a screen never sees a value change under it
- **Rules on device values.** The first rule whose condition matches (`eq`, `ne`, `in`, `not_in`,
  `gte`, `lte`, `exists`, with `all` / `any`) on `platform`, `app_version`, `build`, `channel`,
  `lang`, `region`, `days_since_first_seen` and your own values. A rule wins over an experiment
- **Versions resolved from what each build contains.** A rule or an experiment can carry an
  `app_version` that the server resolved from the features it requires: per platform, a lowest version
  `min` and the versions to leave out `exclude`. The device only checks its `platform` and
  `app_version` against it; a platform with no range does not match. A rule needs `when`,
  `app_version` or both; `requires` and `exclude_app_versions` are for the server and ignored here
- **Experiments in layers.** The set's `experiments` list 2–4 weighted variants, each with the values
  it changes. A person falls in one of 1000 buckets of the experiment's `layer`
  (`hash32("<project>:<id>:<layer>:layer")`), and only the people inside its `buckets` are in it, so
  experiments of one layer never share a person. The variant comes from
  `hash32("<project>:<id>:<experiment>:variant")`; your own devices get the first. A `price_test`
  experiment keeps people without a stable id (`install_id`) on the first variant. With the set's
  `global_holdout`, 5% of people always get the first variant and are not counted. With
  `"rotation": "weekly"`, everyone inside `buckets` gets the same variant, which changes each week from
  `starts_at` (`ExperimentRotation`)
- **Exposure only when shown.** Reading a value records nothing. Call `expose(_:)` when what the key
  changes is on screen: `experiment_exposed` is recorded once per experiment and launch, with
  `experiment`, `variant`, `layer`, `key`, `propensity`, `assignment_source` and `surface`
- **SwiftUI.** `ConfigSwiftUI` adds `Text(param:default:)`, `Color(param:default:)` and
  `.exposesParam(_:)`. They read `RemoteConfigValues.current` and expose the key when the view is made; without
  a config they show the app's default
- **Segments.** A condition can be `{ "segment": "<id>" }` (the person is in it) or
  `{ "segment": "<id>", "not": true }`. The app passes the segments saved before the launch
- **A stable assignment id.** `ConfigAssignment.resolve` uses the App Store's `appTransactionID`
  (kept in the Keychain), else the install id
- **Signed sets.** Give the Ed25519 public keys (two at most: the current one and the next) and a
  fetched set is saved and used only when its `signature` matches; otherwise the set on hand stays
  and `config_rejected(_set, bad_signature)` is recorded
- **No dependencies.** Foundation, CryptoKit, StoreKit and Security only (`ConfigSwiftUI` adds SwiftUI)

## Quick Start

```swift
import ConfigCore

let config = RemoteConfigValues(
    source: BundledConfigSetSource(resource: "config"),   // or a connector that fetches from a server
    bundled: .bundled("config"),                     // config.json in the app bundle
    context: ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja", firstSeenAt: installDate),
    facts: ["is_premium": .bool(isPremium)],
    assignment: await ConfigAssignment.resolve(installID: installID),   // appTransactionID, else the install id
    segments: savedSegments,                         // the person's segments, saved before this launch
    record: { event in analytics.track(event.name, event.parameters) }
)
RemoteConfigValues.current = config

let hard = config.bool("paywall.hard", default: false)
let cta = config.text("paywall.cta", default: "Continue")
let background = config.color("paywall.cta_bg", default: ConfigColor(hex: "#FF7A00")!)
config.expose("paywall.cta")                          // when the button is on screen

Task { await config.refresh() }                       // saved for the next launch
```

In SwiftUI:

```swift
import ConfigSwiftUI
import SwiftUI

struct PaywallButton: View {
    var body: some View {
        Text(param: "paywall.cta", default: "Continue")
            .padding()
            .background(Color(param: "paywall.cta_bg", default: .orange))
    }
}

PaywallView()
    .exposesParam("paywall.layout")
```

A set:

```json
{
  "schema_version": 1, "project": "my-app", "version": 3, "published_at": 0,
  "flags": {
    "paywall.cta": { "type": "text", "default": { "ja": "続ける", "en": "Continue" } },
    "paywall.cta_bg": { "type": "color", "default": "#FF7A00" },
    "paywall.hard": { "type": "bool", "default": false,
      "rules": [{ "when": { "fact": "lang", "eq": "ja" }, "value": true }] }
  },
  "experiments": [{
    "id": "paywall-cta-start-free", "layer": "paywall", "buckets": [0, 500],
    "starts_at": "2026-12-08T00:00:00+09:00", "ends_at": null,
    "variants": [
      { "name": "control", "weight": 50, "values": {} },
      { "name": "start_now", "weight": 50, "values": {
        "paywall.cta": { "ja": "ごほうびを始める", "en": "Start now" },
        "paywall.cta_bg": { "light": "#E85D00", "dark": "#FF9A40" } } }
    ]
  }]
}
```

## API

Main types.

| Type | What it is |
|---|---|
| `RemoteConfigValues` | Typed values by key, fixed for the launch. `text(_:default:)`, `color(_:default:)` and `expose(_:)`; `RemoteConfigValues.current` is the one the app installed |
| `ConfigColor` | A color for light and dark mode, from `#RRGGBB`, `#RRGGBBAA` or a light/dark pair |
| `ConfigSetSource` | Where sets come from: `BundledConfigSetSource` (shipped in the app) or a connector |
| `ConfigStorage`, `ConfigAssignmentStore` | What is kept between launches: the last set and its ETag, and the assignment id |
| `ConfigContext` | The device values rules read; add your own through `RemoteConfigValues(facts:)` |
| `ConfigEvent`, `ConfigRead`, `ConfigValueSource` | What the SDK hands to your analytics (`experiment_exposed`, `config_rejected`), and where each value came from |
| `RulesCore` | The JSON value, the signature check, the conditions and the version comparison shared by config and campaigns. A fetched set is checked with the source's `signingKeys` |
| `ExperimentCore` | The shared hash, layer buckets, variant and holdout used by config and campaigns |
| `ConfigSwiftUI` | `Text(param:default:)`, `Color(param:default:)` and `.exposesParam(_:)` |
| `ConfigTesting` | `FakeConfigSetSource`, `MemoryConfigStorage`, `MemoryConfigAssignmentStore` and `RecordingConfigSink` |
