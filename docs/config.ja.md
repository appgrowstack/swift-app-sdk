[English](config.md) | 日本語

# Config

アプリの中の型の付いた値を、新しいビルドを出さずに変え、端末の値で変え、案に分けて比べる。決めるのは全部端末。

## できること

- **型で読む。** keyで`bool`・`int`・`double`・`string`・`json`を読む（`decode`で自分の型にもできる）。いつもアプリの既定の値を渡す。keyが無い・型が違う・形が合わないときは既定の値
- **起動の間は変えない。**起動では前に保存した組か同梱の組を使う。新しい組は取って次の起動のために保存するので、画面の途中で値が変わらない
- **端末の値の規則。**条件（`eq`・`ne`・`in`・`not_in`・`gte`・`lte`・`exists`と`all`・`any`）が最初に当たった規則の値。使える値は`platform`・`app_version`・`build`・`channel`・`lang`・`region`・`days_since_first_seen`と自分の値
- **バージョンはビルドの中身から決まる。**規則と実験には、サーバーが要る機能から出した`app_version`を付けられる。中身はOSごとの一番小さいバージョン`min`と除くバージョン`exclude`。端末は自分の`platform`と`app_version`がその範囲に入るかだけを見る。範囲の無いOSには当たらない。規則には`when`か`app_version`の少なくとも片方が要る。`requires`と`exclude_app_versions`はサーバーが使う物で、端末は読まない
- **端末で決める実験。**重みの付いた2〜4つの案。同じ人はいつも同じ案で、自分の端末は最初の案。期間の中で`app_version`が端末に合う実験のkeyを起動で初めて読んだときに`config_exposed`を記録する
- **群れ。**条件に`{ "segment": "<id>" }`（その群れにいる）と`{ "segment": "<id>", "not": true }`（いない）を書ける。アプリは起動の前に保存した所属を渡す
- **変わらない割り当てのid。** `ConfigAssignment.resolve`はApp Storeの`appTransactionID`（Keychainに保存）を使い、無ければinstall_id。`config_exposed`に`assignment_source`を付ける
- **署名した組。** Ed25519の公開キー（今のキーと次のキーの2つまで）を渡すと、取った組は`signature`が合う時だけ保存して使う。合わなければ手元の組のままで`config_rejected(_set, bad_signature)`を記録する
- **依存なし。** Foundation・CryptoKit・StoreKit・Securityだけ

## 使い方

```swift
import ConfigCore

let config = AppConfig(
    source: BundledConfigSetSource(resource: "config"),   // or a connector that fetches from a server
    bundled: .bundled("config"),                     // config.json in the app bundle
    context: ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja", firstSeenAt: installDate),
    facts: ["is_premium": .bool(isPremium)],
    assignment: await ConfigAssignment.resolve(installID: installID),   // appTransactionID, else the install id
    segments: savedSegments,                         // the person's segments, saved before this launch
    publicKeys: [ConfigSigningKey(id: "k1", base64: signingKey)!],   // checks the set's signature
    record: { event in analytics.track(event.name, event.parameters) }
)

let hard = config.bool("paywall_hard", default: false)
let headline = config.string("paywall_headline", default: "Keep every book")

Task { await config.refresh() }                       // saved for the next launch
```

組の例:

```json
{
  "schema_version": 1, "project": "my-app", "version": 3, "published_at": 0,
  "flags": {
    "paywall_headline": { "type": "string", "default": "Keep every book",
      "rules": [{ "when": { "fact": "lang", "eq": "ja" }, "value": "Remember every book you read" }] },
    "paywall_hard": { "type": "bool", "default": false,
      "experiment": { "id": "paywall-hard-vs-soft", "starts_at": "2026-12-01T00:00:00Z", "ends_at": null,
        "metric": { "event": "purchase_completed", "within_hours": 168 },
        "variants": [{ "name": "soft", "weight": 50, "value": false }, { "name": "hard", "weight": 50, "value": true }] } }
  }
}
```

## API

主な型。

| 型 | 役割 |
|---|---|
| `AppConfig` | キーごとの型の付いた値。起動の間は変わらない。キーが無い・型が違う時はアプリの既定の値を返す |
| `ConfigSetSource` | 組の取り先。`BundledConfigSetSource`（アプリに同梱）かコネクタ |
| `ConfigStorage`・`ConfigAssignmentStore` | 起動をまたいで持つ物。最後の組とETag、割り当てのid |
| `ConfigContext` | 規則が読む端末の値。アプリの値は`AppConfig(facts:)`で足す |
| `ConfigEvent`・`ConfigRead`・`ConfigValueSource` | SDKがアプリの計測に渡す物と、値の出どころ |
| `ConfigTesting` | `FakeConfigSetSource`・`MemoryConfigStorage`・`MemoryConfigAssignmentStore`・`RecordingConfigSink` |
