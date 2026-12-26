<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./docs/brand/logo-dark.svg">
  <img src="./docs/brand/logo.svg" alt="appgrowstack" height="36">
</picture>

# swift-app-sdk

On-device SDK for iOS apps: analytics, in-app campaigns, remote config, remote screens, session records, support, links, notifications, review prompts, notices, purchases and entitlements, the debug menu, and the launch order. Each feature is a separate library product that works on its own. The `*AppGrowStack` products connect a feature to an AppGrowStack server.

[Japanese](README.ja.md)

## Installation

```swift
.package(url: "https://github.com/appgrowstack/swift-app-sdk.git", exact: "0.38.0")
```

```swift
.product(name: "CampaignCore", package: "swift-app-sdk")
```

Before you move to a new version, read "Before you update" of that version in [CHANGELOG.md](CHANGELOG.md).

## Products

| Feature | Products | Guide |
|---|---|---|
| Analytics | `AnalyticsCore`, `AnalyticsSwiftUI`, `AnalyticsBatchSink`, `AnalyticsTesting` | [docs/analytics.md](docs/analytics.md) |
| Campaigns | `CampaignCore`, `CampaignSwiftUI`, `CampaignTesting` | [docs/campaign.md](docs/campaign.md) |
| Remote config and experiments | `ConfigCore`, `ConfigSwiftUI`, `RulesCore`, `ExperimentCore`, `ConfigTesting` | [docs/config.md](docs/config.md) |
| Remote screens and the campaign runtime | `CampaignCore`, `CampaignWebKit`, `CampaignTesting` | [docs/screens.md](docs/screens.md) |
| Preview | `PreviewCore`, `PreviewAppGrowStack` | [docs/preview.md](docs/preview.md) |
| Session records | `SessionsCore`, `SessionsCapture`, `SessionsSwiftUI`, `SessionsTesting` | [docs/sessions.md](docs/sessions.md) |
| Support | `SupportCore`, `SupportSwiftUI` | [docs/support.md](docs/support.md) |
| Talk (answers as cards) | `TalkCore`, `TalkAppGrowStack` | [docs/talk.md](docs/talk.md) |
| Links | `AppLinks` | [docs/links.md](docs/links.md) |
| Notifications | `RemoteNotifications` | [docs/notifications.md](docs/notifications.md) |
| Review prompts | `ReviewCore`, `ReviewSwiftUI` | [docs/review.md](docs/review.md) |
| Sign-in | `Authentication`, `AuthenticationSession`, `AuthenticationUI`, `AuthenticationApple`, `AuthenticationGoogle`, `AuthenticationFirebase` | [docs/auth.md](docs/auth.md) |
| Paywall and offer windows | `CampaignCore`, `CampaignSwiftUI`, `CampaignWebKit`, `CampaignTesting` | [docs/paywall.md](docs/paywall.md) |
| Purchases and entitlements | `PurchasesCore`, `PurchasesStoreKit`, `PurchasesRevenueCat`, `PurchasesTesting` | [docs/purchases.md](docs/purchases.md) |
| Debug menu | `DebugCore`, `DebugSwiftUI` | [docs/debug.md](docs/debug.md) |
| Notices | `NoticesCore`, `NoticesSwiftUI` | [docs/notices.md](docs/notices.md) |
| Media | `MediaCore`, `MediaSwiftUI` | [docs/media.md](docs/media.md) |
| Actions (one result per tap) | `ActionCore`, `ActionSwiftUI`, `ActionTesting` | [docs/actions.md](docs/actions.md) |
| Launch order and startup stages | `AppLaunchCore` | [docs/launch.md](docs/launch.md) |
| Build environment | `AppEnvironment` | [docs/environment.md](docs/environment.md) |
| AppGrowStack connectors | `AppGrowStackCore`, `CampaignAppGrowStack`, `ConfigAppGrowStack`, `LinksAppGrowStack`, `MediaAppGrowStack`, `NoticesAppGrowStack`, `NotificationsAppGrowStack`, `SessionsAppGrowStack`, `SupportAppGrowStack`, `TalkAppGrowStack`, `PurchasesAppGrowStack`, `DebugAppGrowStack`, `SetupAppGrowStack` | [docs/appgrowstack.md](docs/appgrowstack.md) |

## Requirements

- Swift 6.2
- iOS 17, macOS 14

## License

MIT. See [LICENSE](LICENSE). Changes are in [CHANGELOG.md](CHANGELOG.md).
