# Screens

HTMLのバンドルで組んだマーケティングの画面（ペイウォール・オファー・お知らせ・ホームのカード）を、閉じ込めたWebViewでネイティブに近い手触りで出す。×・出し方・購入のシート・値段の文字はネイティブが持つ。

## Features

- **中身のsha256で名前を付けたバンドル。** 1つの画面は1つのHTML（JS・CSS・画像・動きを中に持つ）。組が届いた時に先に取り、組のsha256と同じ時だけ開く
- **閉じ込め。** `ags-screen://<sha256>/` で開き、CSPで通信を持たない。バンドルの外への移動・保存・許可・JSのダイアログを全部断る
- **ネイティブの手触り。** 画面の外で読み込み、`ready` の後にUIKitで出す。温めたWebView・最初から出るネイティブの×・文字の大きさとダークモードと「動きを減らす」と安全な範囲をCSSに渡す
- **シートのペイウォール。** `presentation: "sheet"` のペイウォールと全画面は、pageSheetのlarge（上の角が丸く、グラバーが付き、後ろの画面が少し見える）にネイティブの×を付けて出す。下へのスワイプで閉じるかは `dismiss.swipe` に従う
- **×の側。** 画面の`close`で、ネイティブの×を文の始まりの側の上（`start`。左から右の言語は左上、アラビア語やヘブライ語など右から左の言語は右上）か、その逆（`end`）に置く。`close`が無い時は右上
- **代わりの画面。** ホストが古い・バンドルが無い・sha256が合わない・1.5秒で `ready` が来ない時は画面の `fallback`、最後はアプリの画面（`skipped`）
- **購入はネイティブ。** バンドルはパッケージの購入を頼むだけ。その人に割り当てたOfferingの物で、ストアの値段を読んだ後だけ通す。値段はストアの文字で、バンドルに書かない。組の`placement_offerings`にあるプレースメントは、その人の値段の段階の代わりにそのOfferingを売る。`products(offering:)`と`purchase(packageID:offering:)`にそのidが来る。購入の途中に来た2回目の`purchase`は同じ答えを返し、何も記録しない。2回タップしても買うのは1回で、`paywall_purchase_result`も1つだけ
- **プランの値段。** `RemoteScreenProduct`は`pricePerDay`（`price_per_day`）と、自動で更新しないパスの`period: .pass`と`passLength`（`pass_length`）を持つ。`RemoteScreenProduct.storeKit(_:packageID:passLength:)`がStoreKitから両方を埋める。自動で更新しない商品は`passLength`を渡す
- **ペイウォールの記録。** ペイウォールは`paywall_shown`（`nth`付き・シートが動き始めた時）・`paywall_purchase_tapped`・`paywall_purchase_result`（`sheet_s`付き）・`paywall_closed`も記録する。欄はKotlinのSDKと同じ。`source`は要求の`source`（ペイウォールを開いたきっかけ）で、無い時はプレースメントの名前。`nth`は`paywallCount:`から取る。起動をまたいで数えるならインストールの回数を渡す
- **画面ごとに持ち続ける。** `host.visible(_:source:facts:)` か、開くボタンに付けた `.remoteScreenVisible("home_trial", facts:)` が、画面の外で読み込み、CSSのアニメーションを止めて持つ。ページの値（`lang`・`region`・画面のfacts・商品・プレースメント・画面）は、ページのJSより前に `window.agsScreenContext` に置く。WebViewは画面の中身・言語・Offeringごとに3つまで持ち、出した後も捨てない。閉じるとページを止めて `{push: "reset"}` を送るので、次のタップでは読み直さずに出す。同じ画面を使う別のプレースメントも同じページを使う。factsや値段が変わったら、読み直さずに `{push: "update", context}` で送る。見えている物、次に多く出した物を残す。メモリーの警告と、新しい組で中身が変わった時に捨てる。出すまで何も記録しない。出した時の `screen_shown` は `prepared: true` を持ち、`ready_ms` は `present` から出すまでを数える。`screen_closed.seconds` は出した時から数える
- **タップの後に待たない。** `present` はすぐにシートを出す。シートが動き始めてから300msで `ready` にならないページは閉じて、アプリのペイウォールを出す（`skipped`）。そのページは次のタップのために持ち続ける。`present(_:registeredAtMs:presented:)` は `presented` を1回だけ `RemoteScreenPresented` で呼ぶ。中身は画面・`render`（`prepared`・`opened`・`fallback`）・持っている画面を使えなかった理由（`RemoteScreenHeldMiss`。`none`・`key_mismatch`・`evicted`・`stale_set`・`failed`・`not_prepared`）・fallbackの理由（`RemoteScreenFallbackReason`。`not_ready`・`failed`・`no_presenter`）と、画面ができた時・シートが動き始めた時・出しきった時。`useRemoteScreens` ではこれが `campaign_presented` になる
- **その場に置く差し込み口。** `RemoteScreenSlot` はカードや帯が `ready` になるまで高さを取らない
- **依存なし。** Foundation・CryptoKit・WebKit・UIKit・SwiftUIだけ

## Quick Start

```swift
import ScreensCore
import ScreensWebKit

let host = RemoteScreenHost(
    bundles: RemoteScreenBundles(fetcher: MyBundleFetcher()),
    purchasing: MyPurchases(),
    actions: [RemoteScreenAppAction("open_habit_new", args: ["template": .init(.string, required: true)]) { args in
        openHabitNew(template: args["template"]?.string)
    }],
    urlHosts: ["example.com"],
    paywallCount: { OccurrenceCount.next("paywall_shown") },
    record: { event in analytics.track(event.name, event.props) }
)
host.warmUp()
await host.prefetch(screens)

let result = await host.present(RemoteScreenRequest(
    screen: screens[0], placement: "locked_feature", source: "limit", campaign: "paywall_locked_feature", offering: "default",
    facts: ["habit_name": .string("Run")]
))
if result == .skipped { showBuiltInPaywall() }
```

その場に置く形:

```swift
VStack {
    RemoteScreenSlot("home_top", facts: ["achieved_count": .int(count)])
    HabitList()
}
.environment(\.remoteScreenHost, host)
```

ボタンが見えている間、画面を持つ形。画面はホストの `visibleResolver` が決める（`useRemoteScreens` が入れる）。

```swift
TrialPanel(onTap: openPaywall)
    .remoteScreenVisible("home_trial", source: "home", facts: ["streak": .int(streak)])
```

## API

主な型。

| 型 | 役割 |
|---|---|
| `RemoteScreenHost`（`ScreensWebKit`） | リモート画面をWebViewに出し、`RemoteScreenResult`で答える |
| `RemoteScreenRequest`・`RemoteScreenResult`・`RemoteScreenSpec` | 何を出すか・どう終わったか・組が書く画面 |
| `RemoteScreenBundles`・`RemoteScreenBundleFetching`・`RemoteScreenBundleStore` | sha256で取って端末に持つバンドル（`FileRemoteScreenBundleStore`） |
| `RemoteScreenPurchasing` | ホストが買う・戻すのに使うprotocol。アプリの課金のコードが実装する |
| `RemoteScreenEvent` | ホストがアプリの計測に渡す記録 |
| `ScreensTesting` | `MemoryRemoteScreenBundleStore`・`FakeRemoteScreenBundleFetcher`・`FakeRemoteScreenPurchasing`・`RecordingRemoteScreenSink` |
