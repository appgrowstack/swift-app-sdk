# Analytics

数え方を宣言する、Swiftのアプリの計測のイベント。数え方の決まりを呼ぶ場所ごとでなく、イベントの定義に置く。

[English](analytics.md)

不具合を調べるためのログではありません。アプリの中で人が何をしたかを、後で分析できる形で記録します。

## 機能

- **数え方はカタログが持つ。** イベントごとに `kind`（`screen`・`impression`・`interaction`・`outcome`）と `dedup` の範囲（`session`・`install`・`always`）をYAMLで宣言します
- **カタログからSwiftを作る。** `Scripts/analytics-gen.py generate` がアプリのイベントの型を書き出すので、イベントの名前の書き間違いや、宣言していないパラメーターでの送信はできません。文字列で送る方法はありません。ジェネレーターはPython 3だけで動きます
- **重複は1か所で除く。** `DedupingAnalytics` がイベントごとに宣言した範囲を当てるので、呼ぶ側で送ったかどうかを確認しません
- **インプレッションの定義が決まっている。** 面積の50%が1.0秒見えたら数えます。`ImpressionTracker` は時計を持たないので、シミュレーターも実際に待つことも無しに決まりをテストできます
- **SwiftUIから送る。** `.trackScreen(_:dwell:)` と `.trackImpression(_:threshold:dwell:)`（iOS 18以降）。クライアントは `.analytics(_:)` で下のビューに渡します
- **CIでの点検。** `analytics-gen.py audit` が、宣言したのに送っていないイベント・2か所から送っている同じイベント・カタログを通らない送信を見つけます
- **共通のカタログ。** `Schema/common/common.yaml` に、どのアプリにもあるイベント（`first_open`・`paywall_*`・`purchase_completed` など）があります。アプリのカタログは `include: common` と書き、自分の値を `extend:` で足します
- **受け取る側も同じカタログ。** `--json` と `--ts` で、サーバーやダッシュボードが照らし合わせるためのカタログを書き出します
- **自分のサーバーにまとめて送る。** `AnalyticsBatchSink` はイベントをファイルに残し、決まったエンベロープでまとめて送ります。アプリは名前・URL・認可のクロージャを渡します
- **インストールとビルドの扱いを1回で。** `InstallID`・`AppEnvironment`（debug・TestFlight・App Store）・`FirstLaunch`（`first_open` を1回だけ送る）・`AnalyticsInternalDevice`（作る側の端末をマークする）
- **覚えているオフのスイッチ。** `AnalyticsSwitch` は計測がオフのときはすべてを捨て、その選択を次の起動でも保ち、送る前の物を消します
- **送った物を見る。** `ConsoleAnalytics` は統合ログに書き、`AnalyticsLogViewer` は端末の上でログを見せます。テスト用に `AnalyticsTesting` の `RecordingAnalytics` があります
- **外部の依存なし。** 計測サービスのSDKは入れていません。アダプターはアプリの中の小さな `AnalyticsClient` です

## はじめに

```swift
import AnalyticsCore
import AnalyticsSwiftUI
import SwiftUI

// analytics-gen.py writes this type from your catalog. Written by hand here to stay short.
enum AppEvent: AnalyticsEvent {
    case homeViewed

    var name: String { "home_viewed" }
    var parameters: [String: AnalyticsValue] { [:] }
    var kind: EventKind { .screen }
    var dedup: DedupScope { .always }
}

@main
struct ExampleApp: App {
    // Repeats collapse by each event's declared scope before they reach the console.
    private let analytics = DedupingAnalytics(ConsoleAnalytics())

    var body: some Scene {
        WindowGroup {
            Text("Home")
                .trackScreen(AppEvent.homeViewed)
                .analytics(analytics)
        }
    }
}
```

### サーバーにつなぐ

この機能は単体で使えます。AppGrowStackのサーバーにつなぐときは、送り先をここで書く代わりに、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 役割 |
|---|---|
| `AnalyticsClient` | アプリが出来事とユーザーのプロパティを送る唯一のprotocol。`ConsoleAnalytics`・`NoopAnalytics`・`MultiplexAnalytics`・`AnalyticsBatchSink`がこれに当たる |
| `AnalyticsEvent`・`AnalyticsUserProperty` | カタログから作った型が従う形。`occurred(at:)`で`DatedEvent`を作る |
| `DedupingAnalytics` | clientを包み、出来事ごとの数え方（`DedupScope`）を当ててから渡す |
| `AnalyticsSwitch` | 本人が計測を止めるスイッチ。どのclientよりも前に置く |
| `InstallID`・`FirstLaunch`・`OccurrenceCount`・`AppEnvironment`（別のモジュール） | install id・最初の起動と`first_open`・インストールごとの回数・ビルドの出どころ |
| `ImpressionTracker`・`ImpressionSession`（`AnalyticsSwiftUI`） | 見たと数える時を決める。`.trackScreen`と表示の修飾子が使う |
| `AnalyticsBatchSink` | 出来事をファイルに溜め、まとめて送る。`BatchPolicy`・`BatchTransport`・`EnvelopeContext`で設定し、`flush()`は`FlushReport`を返す |
| `AnalyticsLog`・`AnalyticsLogViewer`（`AnalyticsSwiftUI`） | 端末の上の最近の出来事。開発者のメニューから開く |
| `RecordingAnalytics`（`AnalyticsTesting`） | テスト用のclient。送るように頼まれた物を覚える |
