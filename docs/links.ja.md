# Links

疑いの無い手がかりだけでインストールの流入元を決め、自分のドメインの短いリンクを作り、アプリを出ずにApp Storeの製品ページを開く。

[English](links.md)

`AttributionReporter` は最初の起動で流入元を1回だけ決め、その答えを持ち続けます。
`ShortLink` は自分のドメインのリンクを作って読み、`StorePagePresenter` はほかのアプリの製品ページをその場で出します。

## 機能

- **確かな手がかりだけ。** 最初の起動を開いたユニバーサルリンク・AdServicesのトークン・本人がOSの貼り付けのボタンで渡したリンクだけを使います。IPアドレス・端末のフィンガープリント・タップの時刻は使わず、クリップボードは本人がタップした後だけ読みます。手がかりが無ければ答えは `organic` です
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
| `/app/` のリンクからApp Storeへ行き、インストールして開き、`LinkPasteButton` をタップする | 付く（`pasted_url`）。アプリはリンクの行き先を開く |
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

### アプリの中へのリンク

`AppLinks` は `https://<domain>/app/<path>?c=<code>` からアプリの画面を開きます。開ける画面は、アプリの `links/routes.json` の行き先です。同じファイルをアプリのバンドルに入れます。

- **サーバーと同じ表。** URLは決まった文字の多い行き先を先に選びます。引数の型に合わない値・ほかのドメイン・`http`・`/l/`・`/go/` は行き先になりません。サーバーが作るリンクも同じ表で決めるので、アプリとサーバーの答えはずれません
- **このバージョンが知らない行き先**は始めの画面（`openStart`）を開き、`unknown_route` を付けて数えます
- **状態の要る行き先**（`needs`：`onboarded`・`signed_in`・`premium`）は、`markReady(_:)` でその状態になったと伝えるまで `pendingDestination` に残ります。起動し直しても残ります
- **数える。** アプリを開いたリンクごとに、`kind: app`・リンクの `code`・`route` を付けた `link_opened` を送ります。`facts` はキャンペーンが端末で読む値です（`acq_channel`・`acq_kind`・`acq_campaign`・`acq_matched_by`・`acq_route`・`last_link_channel`・`last_link_route`・`days_since_link_open`）
- **カスタムスキーム。** `routes.json` に `scheme` があれば、`<scheme>://app/<path>` も同じ行き先を開きます（ほかのアプリの中のブラウザの「アプリで開く」）

```swift
import AppLinks
import SwiftUI

@main
struct MyApp: App {
    @State private var links: AppLinks

    init() {
        let links = AppLinks(
            routes: AppRoutes(webDomain: "example.com", file: try! AppRoutesFile()),   // links/routes.json in the app bundle
            attribution: Self.attribution,                                           // the AttributionReporter above, made first
            openStart: { Router.shared.popToRoot() },
            record: { event in Log.link(event.name, event.parameters) }
        )
        links.register(route: "habit_template") { Router.shared.push(.newHabit(template: $0.params["template"]!)) }
        links.register(route: "rewards") { _ in Router.shared.push(.rewards) }
        _links = State(initialValue: links)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { links.handle(url: $0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { links.handle(url: url) }
                }
        }
    }
}

links.markReady(.onboarded)    // when onboarding ends, and at every launch after it
links.markReady(.signedIn)     // when signed in
```

Associated Domainsに自分のドメインを足します。ドメインの `apple-app-site-association` には `/app/*` を入れ、`/l/*` と `/go/*` は入れません。

```xml
<key>com.apple.developer.associated-domains</key>
<array>
    <string>applinks:example.com</string>
</array>
```

### 入れた後にリンクの続きから始める

アプリの無い人がリンクをタップし、入れてから開いたとき。リンクのページは、App Storeのボタンをタップした時にURLをコピーします。最初の起動で `canOfferPaste` は、クリップボードにWebのURLがあるかだけを中身を読まずに答えます（貼り付けの表示は出ません）。その時だけ最初の画面に `LinkPasteButton`（OSの貼り付けのボタン）を出します。本人がタップした時だけクリップボードを読みます。自分のドメインの `/app/` のURLなら、`needs` がそろった時にその行き先を開き、`pasted_url` として送ります。最初の答えは、タップ・ボタンが画面から消える・`markReady(.onboarded)` のどれかまで待ちます。`link_paste_offered` と `link_paste_tapped`（`matched`）でこの段階を数えます。サーバーの答えの行き先（`Attribution.destination`）は `deliver(_:)` に渡すと同じように1回だけ開き、`link_opened(kind: deferred)` を送ります。

```swift
struct WelcomeView: View {
    let links: AppLinks
    @State private var offerPaste = false

    var body: some View {
        VStack {
            if offerPaste {
                Text("Continue from your link")
                LinkPasteButton(links)
            }
        }
        .task { offerPaste = await links.canOfferPaste }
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
| `AppLinks` | リンクからアプリの行き先を開き、`needs` を待ち、`link_opened` を数える |
| `AppRoutes`・`AppRoutesFile`・`AppRoute`・`AppRouteDestination` | `links/routes.json` の行き先と、URLと行き先の表（`match`・`url(for:code:)`・`preview(for:override:)`） |
| `LinkPasteButton`・`LinkClipboard` | 最初の起動の貼り付けのボタンと、中身を読まずにWebのURLがあるかを見るprotocol |
| `AppLinksStorage` | `AppLinks` が持つ物（待っている行き先と最後のリンク）。`UserDefaultsAppLinksStorage`・`MemoryAppLinksStorage` |
