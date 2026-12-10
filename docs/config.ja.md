[English](config.md) | 日本語

# Config

アプリの中の型の付いた値・文言・色を、新しいビルドを出さずに変え、端末の値で変え、実験で案を比べる。決めるのは全部端末。

## できること

- **型で読む。** keyで`bool`・`int`・`double`・`string`・`json`（`decode`で自分の型にもできる）・`text`・`color`を読む。いつもアプリの既定の値を渡す。keyが無い・型が違う・形が合わないときは既定の値。keyは点でつないだ1〜4つの部分（`paywall.cta`）
- **文言と色。** `text`の値は言語ごとの文字列（`{ "ja": "…", "en": "…" }`）。端末の言語をそのまま探し、無ければ前の部分で探す（`zh-Hant-TW`・`zh-Hant`・`zh`）。どれも無ければアプリの既定の値。`color`の値は`#RRGGBB`・`#RRGGBBAA`か`{ "light": "#…", "dark": "#…" }`で、`ConfigColor`として読む
- **起動中は変えない。** 起動では前に保存した組か同梱の組を使う。新しい組は取って次の起動のために保存するので、画面の途中で値が変わらない
- **端末の値の規則。** 条件（`eq`・`ne`・`in`・`not_in`・`gte`・`lte`・`exists`と`all`・`any`）が最初に当たった規則の値。使える値は`platform`・`app_version`・`build`・`channel`・`lang`・`region`・`days_since_first_seen`と自分の値。規則は実験より先に当てる
- **バージョンはビルドの中身から決まる。** 規則と実験には、サーバーが要る機能から出した`app_version`を付けられる。中身はOSごとの一番小さいバージョン`min`と除くバージョン`exclude`。端末は自分の`platform`と`app_version`がその範囲に入るかだけを見る。範囲の無いOSには当たらない。規則には`when`か`app_version`の少なくとも片方が要る。`requires`と`exclude_app_versions`はサーバーが使う物で、端末は読まない
- **レイヤーに分けた実験。** 組の`experiments`に、重みの付いた2〜4つの案と、案ごとに変える値を書く。人は実験の`layer`の1000の区画のどれかに入り（`hash32("<project>:<id>:<layer>:layer")`）、`buckets`の中の人だけが実験に入る。同じレイヤーの実験は同じ人を取り合わない。案は`hash32("<project>:<id>:<experiment>:variant")`で決まり、自分の端末は最初の案。`price_test`の実験では、変わらないidの無い人（`install_id`）は最初の案のまま。組の`global_holdout`があると、5%の人はいつも最初の案で、数えない。`"rotation": "weekly"`の実験では、`buckets`の中の人全員に同じ案を出し、`starts_at`から週ごとに案を替える（`ExperimentRotation`）
- **見せた時だけ記録する。** 値を読んだだけでは何も記録しない。keyが変える物を画面に出した時に`expose(_:)`を呼ぶと、実験ごと・起動ごとに1回`experiment_exposed`を記録する。中身は`experiment`・`variant`・`layer`・`key`・`propensity`・`assignment_source`・`surface`
- **SwiftUI。** `ConfigSwiftUI`に`Text(param:default:)`・`Color(param:default:)`・`.exposesParam(_:)`がある。`RemoteConfigValues.current`を読み、Viewを作る時にkeyを見せたと記録する。設定が無ければアプリの既定の値を出す
- **群れ。** 条件に`{ "segment": "<id>" }`（その群れにいる）と`{ "segment": "<id>", "not": true }`（いない）を書ける。アプリは起動の前に保存した所属を渡す
- **変わらない割り当てのid。** `ConfigAssignment.resolve`はApp Storeの`appTransactionID`（Keychainに保存）を使い、無ければinstall_id
- **署名した組。** Ed25519の公開キー（今のキーと次のキーの2つまで）を渡すと、取った組は`signature`が合う時だけ保存して使う。合わなければ手元の組のままで`config_rejected(_set, bad_signature)`を記録する
- **依存なし。** Foundation・CryptoKit・StoreKit・Securityだけ（`ConfigSwiftUI`はSwiftUIも使う）

## 使い方

```swift
import ConfigCore

let config = RemoteConfigValues(
    source: BundledConfigSetSource(resource: "config"),   // or a connector that fetches from a server
    bundled: .bundled("config"),                     // config.json in the app bundle
    context: ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja", firstSeenAt: installDate),
    facts: ["is_premium": .bool(isPremium)],
    assignment: await ConfigAssignment.resolve(installID: installID),   // appTransactionID, else the install id
    segments: savedSegments,                         // the person's segments, saved before this launch
    publicKeys: [ConfigSigningKey(id: "k1", base64: signingKey)!],   // checks the set's signature
    record: { event in analytics.track(event.name, event.parameters) }
)
RemoteConfigValues.current = config

let hard = config.bool("paywall.hard", default: false)
let cta = config.text("paywall.cta", default: "Continue")
let background = config.color("paywall.cta_bg", default: ConfigColor(hex: "#FF7A00")!)
config.expose("paywall.cta")                          // when the button is on screen

Task { await config.refresh() }                       // saved for the next launch
```

SwiftUIでは次のように書く。

```swift
import ConfigSwiftUI
import SwiftUI

struct PaywallButton: View {
    var body: some View {
        Text(param: "paywall.cta", default: "Continue")
            .padding()
            .background(Color(param: "paywall.cta_bg", default: .orange))
    }
}

PaywallView()
    .exposesParam("paywall.layout")
```

組の例:

```json
{
  "schema_version": 1, "project": "my-app", "version": 3, "published_at": 0,
  "flags": {
    "paywall.cta": { "type": "text", "default": { "ja": "続ける", "en": "Continue" } },
    "paywall.cta_bg": { "type": "color", "default": "#FF7A00" },
    "paywall.hard": { "type": "bool", "default": false,
      "rules": [{ "when": { "fact": "lang", "eq": "ja" }, "value": true }] }
  },
  "experiments": [{
    "id": "paywall-cta-start-free", "layer": "paywall", "buckets": [0, 500],
    "starts_at": "2026-12-08T00:00:00+09:00", "ends_at": null,
    "variants": [
      { "name": "control", "weight": 50, "values": {} },
      { "name": "start_now", "weight": 50, "values": {
        "paywall.cta": { "ja": "ごほうびを始める", "en": "Start now" },
        "paywall.cta_bg": { "light": "#E85D00", "dark": "#FF9A40" } } }
    ]
  }]
}
```

## API

主な型。

| 型 | 役割 |
|---|---|
| `RemoteConfigValues` | キーごとの型の付いた値。起動中は変わらない。`text(_:default:)`・`color(_:default:)`・`expose(_:)`。`RemoteConfigValues.current`はアプリが置いた物 |
| `ConfigColor` | ライトとダークの色。`#RRGGBB`・`#RRGGBBAA`かライトとダークの組から作る |
| `ConfigSetSource` | 組の取得元。`BundledConfigSetSource`（アプリに同梱）かコネクタ |
| `ConfigStorage`・`ConfigAssignmentStore` | 起動をまたいで持つ物。最後の組とETag、割り当てのid |
| `ConfigContext` | 規則が読む端末の値。アプリの値は`RemoteConfigValues(facts:)`で足す |
| `ConfigEvent`・`ConfigRead`・`ConfigValueSource` | SDKがアプリの計測に渡す物（`experiment_exposed`・`config_rejected`）と、値の出どころ |
| `ExperimentCore` | 設定とキャンペーンが使う共通のハッシュ・レイヤーの区画・案・holdout |
| `ConfigSwiftUI` | `Text(param:default:)`・`Color(param:default:)`・`.exposesParam(_:)` |
| `ConfigTesting` | `FakeConfigSetSource`・`MemoryConfigStorage`・`MemoryConfigAssignmentStore`・`RecordingConfigSink` |
