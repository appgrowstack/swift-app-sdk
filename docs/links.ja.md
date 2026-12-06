# Links

疑いの無い手がかりだけでインストールの流入元を決め、自分のドメインの短いリンクを作り、アプリを出ずにApp Storeの製品ページを開く。

[English](links.md)

`AttributionReporter` は最初の起動で流入元を1回だけ決め、その答えを持ち続けます。
`ShortLink` は自分のドメインのリンクを作って読み、`StorePagePresenter` はほかのアプリの製品ページをその場で出します。

## 機能

- **確かな手がかりだけ。** 最初の起動を開いたユニバーサルリンクと、AdServicesのトークンだけを使います。IPアドレス・端末のフィンガープリント・タップの時刻・クリップボードは使いません。どちらも無ければ答えは `organic` です
- **端末で決める。** `DeviceAttributionResolver` は、自分のドメインで開いたURLの短いリンクとutmを読み、AdServicesのトークンでAppleのAttribution APIに問い合わせます。サーバーに問い合わせる物など、ほかの `AttributionResolving` にも差し替えられます
- **インストールごとに1回・決まるまでやり直す。** 最初の起動では、開いたURLを少し待ってから決めます（`AttributionReporter.defaultURLGrace`・3秒）。通信できないときや、Apple Adsの答えがまだ無いときは次の起動でやり直します。最初の答えを持ち続けるので、後で開いたリンクで流入元は変わりません
- **自分のドメインの短いリンク。** `ShortLink` は `https://<domain>/l/<code>`（作った物）と `https://<domain>/go/<code>`（名前を付けた物）を作って読みます。リンクを作るのはサーバーで、端末はURLを作って読むだけです
- **製品ページをその場で。** `StorePagePresenter.open(_:)` はキャンペーンのトークン（`ct`）とプロバイダーのトークン（`pt`）を付けて `SKStoreProductViewController` を出します。出せなければApp Storeのアプリで開きます
- **外部の依存なし。** Foundationと、プラットフォームにあればStoreKit・AdServicesだけを使います

### iOSで付けられる物と付けられない物

| 流入元 | 付くか |
|---|---|
| Apple Search Ads | 付く（AdServicesのトークン。AppleのAttribution APIが答える） |
| インストールした後まだ開いていない人が、短いリンクかサイトからアプリを開く | 付く（`opened_url`） |
| 短いリンクからApp Storeへ行き、インストールして開く | 付かない。App Storeはインストールしたアプリに何も渡さない。`ct` はApp Store Connectの合計にだけ出る |
| ほかのアプリの紹介（`cross_promo`） | 紹介されたアプリでは付かない。紹介したアプリの `link_opened(kind=store_page)` と、App Store Connectの `ct` で数える |

## はじめに

```swift
import AppLinks
import SwiftUI

@main
struct MyApp: App {
    @State private var attribution = AttributionReporter(
        installID: installID,                 // the id your analytics uses for this install
        appVersion: appVersion,
        resolver: DeviceAttributionResolver(domains: ["example.com"])
    )

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { attribution.noteOpenedURL($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { attribution.noteOpenedURL(url) }
                }
                .task {                       // every launch; it resolves only until decided
                    if let source = await attribution.reportIfNeeded() {
                        print("Installed from", source.source, source.campaign ?? "")
                    }
                }
        }
    }
}
```

### 短いリンクと製品ページ

```swift
let link = ShortLink(domain: "example.com", code: "spring-sale")!   // https://example.com/go/spring-sale
if let opened = ShortLink(url: incomingURL) { route(opened.code) }

await StorePagePresenter.open(StorePage(appID: "1234567890", campaignToken: "spring-sale"))
```

キャンペーンの `open_store_page` の動きとして使うとき:

```swift
.openStorePage(providerToken: "123456") { url in await StorePagePresenter.open(url) }
```

### サーバーにつなぐ

この機能は単体で使えます。AppGrowStackのサーバーにつなぐときは、送り先をここで書く代わりに、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 役割 |
|---|---|
| `AttributionReporter` | このインストールの流入元を、最初の起動で1回だけ伝える |
| `AttributionResolving` | 集めた手がかりから流入元を決める。端末の`DeviceAttributionResolver`かコネクタ |
| `AttributionStorage`・`AppleAdsTokenSource`・`AppleAdsAttributionLookup` | 保存・AdServicesのトークン・Apple Adsの問い合わせのprotocol |
| `ShortLink` | 自分のドメインの短いリンク |
| `StorePage`・`StorePagePresenter` | キャンペーンのトークン付きのApp Storeの製品ページ。アプリを出ずに開く |
