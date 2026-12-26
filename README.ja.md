<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./docs/brand/logo-dark.svg">
  <img src="./docs/brand/logo.svg" alt="appgrowstack" height="36">
</picture>

# swift-app-sdk

iOSアプリに入れるSDK。計測・アプリの中のキャンペーン・リモートの設定・リモートの画面・行動の記録・問い合わせ・リンク・通知・レビューの依頼・購入と権利・デバッグのメニュー・起動の画面を持つ。機能ごとに別のライブラリのproductで、それぞれ単独で動く。`*AppGrowStack` のproductは、機能をAppGrowStackのサーバーにつなぐ。

[English](README.md)

## 入れ方

```swift
.package(url: "https://github.com/appgrowstack/swift-app-sdk.git", exact: "0.38.0")
```

```swift
.product(name: "CampaignCore", package: "swift-app-sdk")
```

バージョンを上げる前に、[CHANGELOG.md](CHANGELOG.md)のそのバージョンの「Before you update」を読む。

## productの一覧

| 機能 | product | 説明 |
|---|---|---|
| 計測 | `AnalyticsCore`・`AnalyticsSwiftUI`・`AnalyticsBatchSink`・`AnalyticsTesting` | [docs/analytics.ja.md](docs/analytics.ja.md) |
| キャンペーン | `CampaignCore`・`CampaignSwiftUI`・`CampaignTesting` | [docs/campaign.ja.md](docs/campaign.ja.md) |
| リモートの設定と実験 | `ConfigCore`・`ConfigSwiftUI`・`RulesCore`・`ExperimentCore`・`ConfigTesting` | [docs/config.ja.md](docs/config.ja.md) |
| リモートの画面とキャンペーンの実行 | `CampaignCore`・`CampaignWebKit`・`CampaignTesting` | [docs/screens.ja.md](docs/screens.ja.md) |
| プレビュー | `PreviewCore`・`PreviewAppGrowStack` | [docs/preview.ja.md](docs/preview.ja.md) |
| 行動の記録 | `SessionsCore`・`SessionsCapture`・`SessionsSwiftUI`・`SessionsTesting` | [docs/sessions.ja.md](docs/sessions.ja.md) |
| 問い合わせ | `SupportCore`・`SupportSwiftUI` | [docs/support.ja.md](docs/support.ja.md) |
| 相談にカードで答える | `TalkCore`・`TalkAppGrowStack` | [docs/talk.ja.md](docs/talk.ja.md) |
| リンク | `AppLinks` | [docs/links.ja.md](docs/links.ja.md) |
| 通知 | `RemoteNotifications` | [docs/notifications.ja.md](docs/notifications.ja.md) |
| レビューの依頼 | `ReviewCore`・`ReviewSwiftUI` | [docs/review.ja.md](docs/review.ja.md) |
| サインイン | `Authentication`・`AuthenticationSession`・`AuthenticationUI`・`AuthenticationApple`・`AuthenticationGoogle`・`AuthenticationFirebase` | [docs/auth.ja.md](docs/auth.ja.md) |
| ペイウォールとオファーの期間 | `CampaignCore`・`CampaignSwiftUI`・`CampaignWebKit`・`CampaignTesting` | [docs/paywall.ja.md](docs/paywall.ja.md) |
| 購入と権利 | `PurchasesCore`・`PurchasesStoreKit`・`PurchasesRevenueCat`・`PurchasesTesting` | [docs/purchases.ja.md](docs/purchases.ja.md) |
| デバッグのメニュー | `DebugCore`・`DebugSwiftUI` | [docs/debug.ja.md](docs/debug.ja.md) |
| お知らせ | `NoticesCore`・`NoticesSwiftUI` | [docs/notices.ja.md](docs/notices.ja.md) |
| メディア | `MediaCore`・`MediaSwiftUI` | [docs/media.ja.md](docs/media.ja.md) |
| 操作（タップごとに結果を1つ） | `ActionCore`・`ActionSwiftUI`・`ActionTesting` | [docs/actions.ja.md](docs/actions.ja.md) |
| 起動の順番と段階 | `AppLaunchCore` | [docs/launch.ja.md](docs/launch.ja.md) |
| ビルドの環境 | `AppEnvironment` | [docs/environment.ja.md](docs/environment.ja.md) |
| AppGrowStackのコネクタ | `AppGrowStackCore`・`CampaignAppGrowStack`・`ConfigAppGrowStack`・`LinksAppGrowStack`・`MediaAppGrowStack`・`NoticesAppGrowStack`・`NotificationsAppGrowStack`・`SessionsAppGrowStack`・`SupportAppGrowStack`・`TalkAppGrowStack`・`PurchasesAppGrowStack`・`DebugAppGrowStack`・`SetupAppGrowStack` | [docs/appgrowstack.ja.md](docs/appgrowstack.ja.md) |

## 動く環境

- Swift 6.2
- iOS 17・macOS 14

## ライセンス

MIT。[LICENSE](LICENSE)を見る。変更は[CHANGELOG.md](CHANGELOG.md)。
