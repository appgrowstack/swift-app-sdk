# Preview

Read the preview catalog of an organization and open every screen, pattern, campaign variant and notice the way a
real device shows it. Used by the preview app that ships only to internal testers.

## Features

- **One catalog.** `PreviewCatalog` holds each project's sandbox and production campaigns, its screens with example
  data, the experiment variants that change a screen, notices, theme CSS and the pattern examples. It holds no
  person data
- **Variant choices.** `PreviewScreenChoice.choices(for:params:experiments:)` turns a campaign's screen into the
  set's default screen followed by each experiment variant's screen, in the catalog's order
- **Example data.** `RemoteScreenFixture` and `RemoteScreenFixtureSetup` (`CampaignCore`) open a screen with the
  example prices and facts. `RemoteScreenFixturePurchasing` answers every purchase with `cancelled` and every
  restore with `nothing`
- **Pattern themes.** `PreviewTheme.applying(_:to:)` puts a project's theme CSS into a pattern's
  `<style data-ags-theme>` block
- **Pairing.** `PreviewAppGrowStack.pair(url:)` reads a 10-minute pairing link from a QR code and keeps the device
  token in the Keychain (this device only). The catalog is read with `ETag`, patterns and bundles are checked by
  sha256
- **Open like the app.** `PreviewAppGrowStack.opening(_:in:lang:)` and `opening(_:example:css:lang:)` return a
  `PreviewScreenOpening`: the checked bundle (a pattern with the project's theme), the request and the example data.
  `host()` makes a `RemoteScreenHost` that shows it with the same sheet, close button and inline slot as a product
  app. The screen gets the same setup as `RemoteScreenFixtureSetup`
- **Sandbox only.** A production build neither pairs nor reads. Nothing is measured: pass
  `PreviewAppGrowStack.discard` as the screen record

## Quick Start

```swift
import PreviewAppGrowStack
import PreviewCore
import CampaignCore

let preview = PreviewAppGrowStack(deviceName: UIDevice.current.name)
try await preview.pair(url: scannedURL)
let catalog = try await preview.catalog()
let project = catalog.projects[0]
let campaign = project.stages.sandbox!.campaigns[0]
let choices = project.choices(for: campaign)
let screen = project.screens(choices[0].screen)[0]
let opening = try await preview.opening(screen, in: project, lang: "en")
_ = await opening.host().present(opening.request)
```

## API

| Type | What it is |
|---|---|
| `PreviewCatalog` (`PreviewCore`) | The catalog and its parts (`PreviewProject`, `PreviewCampaign`, `PreviewScreen`, `PreviewExperiment`, `PreviewNotice`, `PreviewPattern`) |
| `PreviewScreenChoice` (`PreviewCore`) | One screen to show for a campaign, with its experiment and variant |
| `PreviewTheme` (`PreviewCore`) | Puts theme CSS into a pattern's HTML |
| `RemoteScreenFixtureSetup`, `RemoteScreenFixture`, `RemoteScreenFixturePurchasing` (`CampaignCore`) | Opens a screen with example data |
| `PreviewAppGrowStack` (`PreviewAppGrowStack`) | Pairs the device and reads the catalog, patterns and bundles |
| `PreviewScreenMapping` (`PreviewAppGrowStack`) | Turns catalog screens, patterns and example data into `RemoteScreenSpec` and `RemoteScreenFixture` |
| `PreviewScreenOpening` (`PreviewAppGrowStack`) | One screen or pattern ready to open with its example data, and the `RemoteScreenHost` that shows it |
