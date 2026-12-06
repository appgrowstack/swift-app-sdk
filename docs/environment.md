# Build environment

`AppEnvironment` decides once whether this build is the store build (`production`) or a build for testing (`sandbox`), and why. Every connector sends it, so the server can count only the store builds and still show the test builds when asked.

| Reason | Value | `channel` |
|---|---|---|
| `app_store` | `production` | `appstore` |
| `testflight` | `sandbox` | `testflight` |
| `xcode`, `simulator`, `debug_build`, `development_signed` | `sandbox` | `debug` |

The order: a DEBUG build is `debug_build`, the simulator is `simulator`. Otherwise the verified environment of `AppTransaction.shared` decides (`Production` → `app_store`, `Xcode` → `xcode`, `Sandbox` → `development_signed` when the app carries `embedded.mobileprovision`, else `testflight`).

## Quick Start

```swift
import AppEnvironment
import AppGrowStackCore

let stack = AppGrowStack(publicKey: "pk_…", server: .production, installID: installID, app: .current())

Task { await AppEnvironment.refresh() }
```

- `AppEnvironment.current` answers at once. It uses the value the last `refresh()` verified and saved; before the first one it reads the receipt name (`sandboxReceipt`) and `embedded.mobileprovision`.
- `AppEnvironment.refresh()` checks `AppTransaction.shared` and saves the answer for the next launch.
- `AppEnvironment.resolve(isDebugBuild:isSimulator:hasEmbeddedProvisioningProfile:storeEnvironment:receiptName:)` is the pure rule, for tests.

## What is sent

- The header `AppGrowStack-Environment: <value>/<reason>` on every request (`sandbox/simulator`).
- `environment` and `environment_reason` in the analytics envelope and in the session device.
- `channel` in the envelope, the session, the support context, campaigns and config comes from `environment.channel`. Apps no longer pass a channel.

## Preview a campaign

On a `sandbox` build only, a campaign can be shown without its limits, audience, holdout, the product-wide holdout and priority:

```sh
xcrun simctl launch booted com.example.app -AppGrowStackPreview paywall-locked-feature
xcrun simctl launch booted com.example.app -AppGrowStackPreview paywall-locked-feature=paywall_dark_v2,home-reward-card
```

`useRemoteScreens` reads the launch argument. `=screen` swaps the screen for one in the set. Campaigns and screens that are not in the set are not shown. Without the connector, set `CampaignEngine.preview = CampaignPreview.parse("…")`. A preview records no `campaign_eligible`.
