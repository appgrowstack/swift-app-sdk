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
import ConfigAppGrowStack
import RulesCore

let stack = AppGrowStack(publicKey: "pk_…", signingKeys: [SigningKey(id: "k1", base64: "…")!], server: .production,
                         installID: installID, assignment: { await .resolve(installID: installID) }, app: .current())

Task { await AppEnvironment.refresh() }
```

- `AppEnvironment.current` answers at once. It uses the value the last `refresh()` verified and saved; before the first one it reads the receipt name (`sandboxReceipt`) and `embedded.mobileprovision`.
- `AppEnvironment.refresh()` checks `AppTransaction.shared` and saves the answer for the next launch.
- `AppEnvironment.resolve(isDebugBuild:isSimulator:hasEmbeddedProvisioningProfile:storeEnvironment:receiptName:)` is the pure rule, for tests.

## What is sent

- The header `AppGrowStack-Environment: <value>/<reason>` on every request (`sandbox/simulator`).
- `environment` and `environment_reason` in the analytics envelope and in the session device.
- `channel` in the envelope, the session, the support context, campaigns and config comes from `environment.channel`. Apps no longer pass a channel.

## Preview a campaign or a variant

On a `sandbox` build only, a preview link shows a campaign without its limits, audience, holdout, the product-wide holdout and priority, and puts this device in an experiment variant. The appgrowstack console and `app-growth` CLI show the link as a QR code:

```text
https://example.com/app/preview/paywall-locked-feature=paywall_dark_v2,home-reward-card,experiment=paywall-copy:bold
```

The items are joined by `,`. `<campaign>` shows a campaign, `<campaign>=<screen>` swaps its screen for one in the set, and `experiment=<experiment>:<variant>` puts the device in that variant (rules, buckets, the schedule and the product-wide holdout are skipped). Items that cannot be read are dropped. Pass the link from your Universal Links handler:

```swift
.onOpenURL { url in
    if stack.handlePreview(url: url) { return }
}
```

`handlePreview(url:)` returns `false` and changes nothing on a `production` build or for another link. `stack.campaignRuntime` applies the campaigns, and `stack.usePreview(config)` (`ConfigAppGrowStack`) applies the variants to a `RemoteConfigValues`. Campaigns, screens and variants that are not in the set are not shown. Without the connectors, set `CampaignEngine.preview` and `RemoteConfigValues.preview` (`ConfigPreview`) yourself. A preview records no `campaign_eligible`. The forced variant still sends `experiment_exposed`, which a `sandbox` build keeps out of the numbers.
