# Campaign

アプリを再提出せずに、合う人に合う物をアプリの中で出す。出すかどうかは端末が決める。

[English](campaign.md)

キャンペーンには、アプリ自身の画面（プレースメント）の名前・そこに渡す値・きっかけの出来事・相手の条件・回数・比べるために出さない人（holdout）を書きます。

## 機能

- **出すのはアプリの画面だけ。** アプリが登録し、審査を通ったバイナリにあるプレースメントだけを出します。後から取る画面とSDKの見た目はありません。例外は型 `screen` のキャンペーンのリモート画面です
- **型ごとの既定。** `trial_offer`・`review_ask`（OSの評価のダイアログだけ。前に何も挟まない）・`cross_promo` は、既定のプレースメントと動きを持っています（`CampaignTemplate`）
- **理由付きの純粋な判定。** `CampaignRules.decide` は時計・保存先・通信を読まず、出すキャンペーンか、キャンペーンごとの出さない理由を返します。順番は、古い組・使えない・期間外・きっかけ無し・回数・端末の条件・サーバーの条件・holdout・優先・文と画像です
- **待った後にもう一度見る。** ほかの全画面が出ている間は待ち、その後に組と回数を読み直します。待っている間に止めた・一時停止した・期間が終わったキャンペーンは出しません
- **バージョンはビルドの中身から決まる。** キャンペーンの `app_version` は直接書きません。サーバーがキャンペーンに要る機能から、OSごとの一番小さいバージョン `min` と除くバージョン `exclude` を出します（`{ "ios": { "min": "3.3.0", "exclude": ["3.4.0"] } }`）。端末は自分のバージョンがその範囲に入るかだけを見ます。範囲の無いOSには出しません。`app_version` が無い・この形でないキャンペーンは `invalid` で飛ばします
- **出来事は型のまま。** 出来事の値は型を落とさずに受けるので、`count gte 3` は `3` に当たります。数を文字列の `"3"` で渡すと、当たらないまま気づけない状態にせず `type_mismatch` を記録します
- **どのキャンペーンにもholdoutを置き、両方の側で数える。** キャンペーンは`layer`と、そのレイヤーの1000の区画の範囲`holdout`（`[from, to)`。置かないなら`null`）を持ちます。人の区画は設定の実験と同じ`floor(hash32("<project>:<id>:<layer>:layer") × 1000 / 2³²)`で、範囲に入れば出さない側です。側は一度決まったら変わりません。どちらの側も `campaign_eligible(side)` を記録するので、2つの集まりを比べられます。記録にはその側を選んだ確率（`propensity`。範囲の幅 ÷ 1000）と組のversion（`policy_version`）が付きます。組のpolicyの`global_holdout`が`true`のとき、レイヤー`global`の区画が`[0, 50)`の人にはどのキャンペーンも出さず（結果は`global_holdout`）、`campaign_eligible`も記録しません。自分の端末は入りません
- **設定の実験から値を受ける。** `show.values`の文言と文字列には`{ "param": "<key>" }`を書けます。値は`params:`を通して設定から読みます（`CampaignAppGrowStack`の`CampaignParams.config()`は`RemoteConfigValues.current`を読みます）。値の無いkeyは、文言が無い時と同じくそのキャンペーンを飛ばします。キャンペーンを出したら、読んだkeyを見せたと伝えるので、設定が`surface: screen`の`experiment_exposed`を記録します。キャンペーンは自分の案を持ちません
- **群れ。** 条件にサーバーが計算した群れを書けます。`{ "segment": "power_free" }` はその群れにいる人に、`{ "segment": "power_free", "not": true }` はいない人に当たります。所属は `segments:` で渡し、判定のたびに読みます
- **リモート画面。** 型 `screen` のキャンペーン（組の `screen_campaigns`）は、アプリの `placements` と1つの `screen` を持ちます。`screen`は組の `screens` の画面のidか、設定の実験に選ばせる`{ "param": "<key>" }`です。`decideScreen(placement:facts:)` は出来事と同じ順（期間・回数の上限・プレースメントの値と群れを使う対象・holdout・優先）で判定し、画面か、holdoutか、何も無いかを返します。出したら `screenShown(_:)`（keyを見せたと伝えます）、閉じたら `screenFinished(_:purchased:)` を呼びます。組の `screens` と `pricing.tiers` は `CampaignSet.screens` と `priceTiers` で読めます。タップから全部を行うのは `CampaignRuntime` です（[リモートの画面](screens.ja.md#campaign-runtime)）
- **出来事の後の画面。** `placements` が `["on_event"]` の型 `screen` のキャンペーンは `triggers` を持ち、`review_ask`・`survey` と一緒に出来事の判定で組の順に見ます。1つの出来事で出すのは1件だけです。きっかけは数え（`"count": { "within_days": 7, "eq": 3 }`。今の出来事を入れた数）と待ち（`delay_seconds`。30まで）を持てます。対象は `event_count` と `days_since_event` を読めます。エンジンは出来事と `where` ごとの数を端末に90日分持ちます。端末でまだ分からない数は `count_not_ready` で飛ばし、キャンペーンごとに1回だけ記録します。待つ間に `screen_viewed` の画面が変わるか裏に回ったら `moved_on` で出しません。選んだ画面は `presentScreen` に渡します（`CampaignRuntime` が入れます）
- **訪問。** エンジンは起動の時と、30分以上裏にあった後に前に戻った時に `session_started`（`cold`・`session_number`・`minutes_since_last`）を送ります。iOSではアプリの出入りを自分で見ます。ほかでは `enteredBackground()` と `enteredForeground()` を呼びます。きっかけに `session_started` を書けます。新しい訪問では `max_per_session` を0から数えます
- **製品の決まり。** 組の `policy` は `max_per_session`・`max_per_day`・`min_minutes_between`（既定10。`CampaignHistory.lastPopupAt` から数えます）を持ちます。止めるのはSDKが開く物（出来事の判定のキャンペーンと、断ったペイウォールの後のプレースメント）だけです。本人が開くプレースメントは止めませんが、全画面・シート・真ん中の1枚・ペイウォールを出した時刻は `min_minutes_between` の数え始めにします。断ったペイウォールの後の申し出は、そのペイウォールの前に出した物から数えます。この3つが、まだ出していないキャンペーンを止め、端末で分かる条件に合っていれば、`campaign_skipped`（`limited_max_per_session`・`limited_max_per_day`・`limited_min_minutes_between`）をキャンペーンごとに1回だけ記録します。サーバーの値が要るキャンペーンでは記録しません
- **署名した組。** 組は`CampaignSetFetching`の`signingKeys`（Ed25519、2つまで。コネクタは`AppGrowStack`に渡した物を返す）で確認します。`signature` が合わない組は使わず、`campaign_rejected(_set, bad_signature)` を記録します
- **出さない側に倒れる。** 手元に組があれば、次の組を取得する間もすぐに判定します。通信できないときも手元の組を `cache_hours`（既定は72時間）まで使います。使える組が無いとき、出す場所は起動の最初の取得を1秒まで待ち、間に合わなければ何も出しません。イベントは最初の取得が終わってから判定します。読めない組が届いたら前の組を使います。知らないプレースメント・動き・値・演算子・紹介先や型のずれは、そのキャンペーンだけを飛ばし、`campaign_rejected` を1回だけ記録します
- **計測はアプリの計測へ。** `campaign_*`・`app_updated`・`link_opened` をクロージャに渡すだけで、SDKは何も送りません
- **単体で動く。** `BundledCampaignSetFetcher` はアプリのバンドルに同梱した組のJSONを読みます。ほかから取るときは、`CampaignSetFetching` を満たす別の物に差し替えます
- **外部の依存なし。** Foundation・Observation・CryptoKitだけ。SwiftUIは `CampaignSwiftUI`、WebKitは `CampaignWebKit` の中だけです

### 型

| 型 | プレースメント（種類） | 動き | 補足 |
|---|---|---|---|
| `trial_offer` | `CampaignTemplate.TrialOffer`（modal） | `.startTrial(_:)` | カードとお試しはアプリが持つ |
| `review_ask` | `CampaignTemplate.ReviewAsk`（system） | `.requestReview(_:)` | 結果はいつも `completed`。`max_per_app_version: 1` |
| `cross_promo` | `CampaignTemplate.CrossPromo`（modal） | `.openStorePage(providerToken:open:)` | 組の `targets[target]` のApp Storeのページを開き、`link_opened(kind=store_page)` を記録する |

`system` のプレースメント（`review_ask`）には画面がありません。出すときに動きをすぐ呼びます。

## はじめに

アプリが登録するプレースメント・値・動きを渡してエンジンを作ります。

```swift
import CampaignCore

let campaigns = CampaignEngine(
    fetcher: BundledCampaignSetFetcher(resource: "campaigns"),   // the set shipped in the app
    context: CampaignContext(appVersion: version, build: build, channel: channel, lang: lang, region: region),
    person: { people.personID },          // a stable id for the person (the install id until you have one)
    isInternalDevice: { debug.isInternalDevice },
    placements: [CampaignTemplate.TrialOffer.self, CampaignTemplate.ReviewAsk.self],
    facts: [
        .device("is_premium", .bool) { .bool(premium.isPremium) },
        .server("trial_eligible", .bool) { try await .bool(trial.isEligible()) },
    ],
    actions: [
        .startTrial { request in await trialFlow.start(from: request.trigger) },
        .requestReview { await review.requestSystemPrompt() },
    ],
    record: { event in analytics.track(event.name, event.parameters) },
    isBusy: { router.hasFullScreen }
)
```

組を読み直し、出来事を渡し、プレースメントを自分の画面で出します。

```swift
import CampaignSwiftUI

RootView()
    .campaignPlacement(CampaignTemplate.TrialOffer.self, in: campaigns) { offer in
        TrialOfferCard(values: offer.values, onPrimary: offer.tap, onClose: { offer.dismiss(.secondary) })
    }
    .task { await campaigns.refresh() }   // and again on return to the foreground

campaigns.observe("paywall_closed", ["result": "continue_free", "source": "habit_limit"])
campaigns.observe("exchange_completed", ["count": 3])   // an Int, not "3"
```

出来事はアプリの計測で1回だけ送り、エンジンには型を保ったまま、送り先の1つとして聞かせます（キャンペーンは計測の機能に依存しません）。

```swift
struct CampaignAnalyticsTap: AnalyticsClient {
    let campaigns: any CampaignEventObserving
    func track(_ name: String, _ parameters: [String: Any]) {
        campaigns.observe(name, parameters.compactMapValues(CampaignValue.init(any:)))
    }
}
```

アプリのテストでは、登録した物を `campaigns/manifest.json` と比べて確認します。

```swift
try CampaignManifest.verify(campaigns.registry, against: manifestURL)
```

### サーバーにつなぐ

この機能は単体で使えます。AppGrowStackのサーバーにつなぐときは、送り先をここで書く代わりに、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 役割 |
|---|---|
| `CampaignEngine` | 組を取り、出来事を聞き、決め、画面が空くまで待ち、アプリに`CampaignPresentation`を渡す |
| `CampaignPlacement` | キャンペーンを出せるアプリの中の場所。ビューは型の付いた値とタップ・閉じるの呼び出しを持つ`CampaignOffer`を受ける |
| `CampaignTemplate` | キャンペーンの型ごとに用意した差し込み口 |
| `CampaignAction` | キャンペーンの`on_tap`が名指す動き。エンジンに登録する |
| `CampaignSetFetching` | 組の取得元。`BundledCampaignSetFetcher`（アプリに同梱）かコネクタ |
| `CampaignStorage`・`CampaignClock`・`CampaignImagePrefetching` | 保存（`FileCampaignStorage`）・時刻・画像（`URLSessionImagePrefetcher`）のprotocol |
| `CampaignEventObserving` | アプリの計測が出来事を流すprotocol。エンジンはここで出来事を聞く |
| `CampaignManifest` | アプリの`campaigns/manifest.json`。アプリが登録した物と比べて確認する |
| `CampaignContext`・`CampaignEvent` | 条件が読むビルドと端末の値と、エンジンがアプリの計測に渡す記録 |
| `.campaignPlacement(_:in:style:isBusy:content:)`（`CampaignSwiftUI`） | SwiftUIで差し込み口を出す |
| `CampaignTesting` | `FakeCampaignSetFetcher`・`FakeCampaignClock`・`InMemoryCampaignStorage`・`CampaignEventRecorder`・`FakeImagePrefetcher` |
