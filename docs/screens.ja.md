# Screens

HTML のバンドルで組んだマーケティングの画面（ペイウォール・オファー・お知らせ・ホームのカード）を、閉じ込めた WebView でネイティブに近い手触りで出す。×・出し方・購入のシート・値段の文字はネイティブが持つ。

## Features

- **中身の sha256 で名前を付けたバンドル。** 1つの画面は1つの HTML（JS・CSS・画像・動きを中に持つ）。組が届いた時に先に取り、組の sha256 と同じ時だけ開く
- **閉じ込め。** `ags-screen://<sha256>/` で開き、CSP で通信を持たない。バンドルの外への移動・保存・許可・JS のダイアログを全部断る
- **ネイティブの手触り。** 画面の外で読み込み、`ready` の後に UIKit で出す。温めた WebView・最初から出るネイティブの×・文字の大きさとダークモードと「動きを減らす」と安全な範囲を CSS に渡す
- **シートのペイウォール。** `presentation: "sheet"` のペイウォールと全画面は、pageSheet の large（上の角が丸く、つまみが付き、後ろの画面が少し見える）にネイティブの×を付けて出す。下へのスワイプで閉じるかは `dismiss.swipe` に従う
- **代わりの画面。** ホストが古い・バンドルが無い・sha256 が合わない・1.5秒で `ready` が来ない時は画面の `fallback`、最後はアプリの画面（`skipped`）
- **購入はネイティブ。** バンドルはパッケージの購入を頼むだけ。その人に割り当てた Offering の物で、ストアの値段を読んだ後だけ通す。値段はストアの文字で、バンドルに書かない
- **その場に置く差し込み口。** `RemoteScreenSlot` はカードや帯が `ready` になるまで高さを取らない
- **依存なし。** Foundation・CryptoKit・WebKit・UIKit・SwiftUI だけ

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
    record: { event in analytics.track(event.name, event.props) }
)
host.warmUp()
await host.prefetch(screens)

let result = await host.present(RemoteScreenRequest(
    screen: screens[0], placement: "locked_feature", campaign: "paywall_locked_feature", offering: "default",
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
