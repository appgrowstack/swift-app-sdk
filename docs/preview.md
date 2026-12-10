# Preview

Read the preview catalog of an organization and open every screen, pattern, campaign variant and notice the way a
real device shows it. Used by the preview app that ships only to internal testers.

## Features

- **One catalog.** `PreviewCatalog` holds each project's sandbox and production campaigns, its screens with example
  data, the experiment variants that change a screen, notices, theme CSS and the pattern examples. It holds no
  person data
- **Variant choices.** `PreviewScreenChoice.choices(for:params:experiments:)` turns a campaign's screen into the
  set's default screen followed by each experiment variant's screen, in the catalog's order
- **Example data.** `RemoteScreenFixture` and `RemoteScreenFixtureSetup` (`ScreensCore`) open a screen with the
  example prices and facts. `RemoteScreenFixturePurchasing` answers every purchase with `cancelled` and every
  restore with `nothing`
- **Pattern themes.** `PreviewTheme.applying(_:to:)` puts a project's theme CSS into a pattern's
  `<style data-ags-theme>` block
- **Pairing.** `PreviewAppGrowStack.pair(url:)` reads a 10-minute pairing link from a QR code and keeps the device
  token in the Keychain (this device only). The catalog is read with `ETag`, patterns and bundles are checked by
  sha256
- **Sandbox only.** A production build neither pairs nor reads. Nothing is measured: pass
  `PreviewAppGrowStack.discard` as the screen record

## Quick Start

```swift
import PreviewAppGrowStack
import PreviewCore
import ScreensCore

let preview = PreviewAppGrowStack(deviceName: UIDevice.current.name)
try await preview.pair(url: scannedURL)
let catalog = try await preview.catalog()
let project = catalog.projects[0]
let campaign = project.stages.sandbox!.campaigns[0]
let choices = project.choices(for: campaign)
```

## API

| Type | What it is |
|---|---|
| `PreviewCatalog` (`PreviewCore`) | The catalog and its parts (`PreviewProject`, `PreviewCampaign`, `PreviewScreen`, `PreviewExperiment`, `PreviewNotice`, `PreviewPattern`) |
| `PreviewScreenChoice` (`PreviewCore`) | One screen to show for a campaign, with its experiment and variant |
| `PreviewTheme` (`PreviewCore`) | Puts theme CSS into a pattern's HTML |
| `RemoteScreenFixtureSetup`, `RemoteScreenFixture`, `RemoteScreenFixturePurchasing` (`ScreensCore`) | Opens a screen with example data |
| `PreviewAppGrowStack` (`PreviewAppGrowStack`) | Pairs the device and reads the catalog, patterns and bundles |
| `PreviewScreenMapping` (`PreviewAppGrowStack`) | Turns catalog screens, patterns and example data into `RemoteScreenSpec` and `RemoteScreenFixture` |
