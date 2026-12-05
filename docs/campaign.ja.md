# Campaign

アプリを出し直さずに、合う人に合う物をアプリの中で出す。出すかどうかは端末が決める。

[English](campaign.md)

キャンペーンには、アプリ自身の画面（プレースメント）の名前・そこに渡す値・きっかけの出来事・相手の条件・回数・比べるために出さない人（holdout）を書きます。

## 機能

- **出すのはアプリの画面だけ。** アプリが登録し、審査を通ったバイナリにあるプレースメントだけを出します。HTML・後から取る画面・SDKの見た目はありません
- **型ごとの既定。** `trial_offer`・`review_ask`（OSの評価のダイアログだけ。前に何も挟まない）・`whats_new`・`cross_promo` は、既定のプレースメントと動きを持っています（`CampaignTemplate`）
- **理由付きの純粋な判定。** `CampaignRules.decide` は時計・保存先・通信を読まず、出すキャンペーンか、キャンペーンごとの出さない理由を返します。順番は、古い組・使えない・期間外・きっかけ無し・回数・端末の条件・サーバーの条件・holdout・優先・文と画像です
- **待った後にもう一度見る。** ほかの全画面が出ている間は待ち、その後に組と回数を読み直します。待っている間に止めた・一時停止した・期間が終わったキャンペーンは出しません
- **バージョンはビルドの中身から決まる。** キャンペーンの `app_version` は手で書きません。サーバーがキャンペーンに要る機能から、OSごとの一番小さいバージョン `min` と除くバージョン `exclude` を出します（`{ "ios": { "min": "3.3.0", "exclude": ["3.4.0"] } }`）。端末は自分のバージョンがその範囲に入るかだけを見ます。範囲の無いOSには出しません。`app_version` が無い・この形でないキャンペーンは `invalid` で飛ばします
- **出来事は型のまま。** 出来事の値は型を落とさずに受けるので、`count gte 3` は `3` に当たります。数を文字列の `"3"` で渡すと、当たらないまま気づけない状態にせず `type_mismatch` を記録します
- **どのキャンペーンにもholdoutを置き、両方の側で数える。** 側は人のid（`hash32("<project>:<person>:<id>:holdout")`）で決まり、一度決まったら変わりません。どちらの側も `campaign_eligible(side)` を記録するので、2つの集まりを比べられます。記録にはその側を選んだ確率（`propensity`）と組のversion（`policy_version`）が付きます。組のpolicyの`global_holdout`が`true`のとき、`hash32("<project>:<person>:global_holdout") / 2³² < 0.05`の人にはどのキャンペーンも出さず（結果は`global_holdout`）、`campaign_eligible`も記録しません。自分の端末は入りません
- **キャンペーンに案を2つ。** キャンペーンには `variants`（`id`・`values`・任意の `text_key`）を2つ書けます。案の値はキャンペーンの値に重ね、`show` と同じ決まりで読みます。出す側の人の案は `hash32("<project>:<person>:<id>:variant")` と組の `allocations` の重みで決まります（配分が無ければ等しい重み、重み0は止めた案）。自分の端末は止めていない最初の案です。`campaign_eligible`・`campaign_shown`・`campaign_tapped`・`campaign_dismissed`・`campaign_action_completed` に `variant` が付き、`propensity` と `policy_version` は案の確率と配分のバージョンになります
- **群れ。** 条件にサーバーが計算した群れを書けます。`{ "segment": "power_free" }` はその群れにいる人に、`{ "segment": "power_free", "not": true }` はいない人に当たります。所属は `segments:` で渡し、判定のたびに読みます
- **リモート画面。** 型 `screen` のキャンペーン（組の `screen_campaigns`）は、アプリの `placements` と1〜4つの `variants`（組の `screens` の画面と重み。1つの時は比べずに配る）を持ちます（`"allocation": "auto"` なら組の `allocations` の重み）。`decideScreen(placement:facts:)` は出来事と同じ順（期間・回数の上限・プレースメントの値と群れを使う対象・holdout・優先）で判定し、画面か、holdoutか、何も無いかを返します。出したら `screenShown(_:)`、閉じたら `screenFinished(_:purchased:)` を呼びます。組の `screens` と `pricing.tiers` は `CampaignSet.screens` と `priceTiers` で読めます
- **署名した組。** `publicKeys:`（Ed25519、2つまで）を渡すと、`signature` が合わない組は使わず、`campaign_rejected(_set, bad_signature)` を記録します
- **割り当ての材料。** `assignmentSource:`（`app_transaction`・`android_id`・`install_id`）を渡すと、`campaign_eligible` に `assignment_source` が付きます
- **出さない側に倒れる。** 起動の直後は最初の取得を待ってから判定します。通信できないときは手元の組を `cache_hours`（既定は72時間）まで使い、その後は何も出しません。読めない組が届いたら前の組を使います。知らないプレースメント・動き・値・演算子・紹介先や型のずれは、そのキャンペーンだけを飛ばし、`campaign_rejected` を1回だけ記録します
- **計測はアプリの計測へ。** `campaign_*`・`app_updated`・`link_opened` をクロージャに渡すだけで、SDKは何も送りません
- **単体で動く。** `BundledCampaignSetFetcher` はアプリのバンドルに同梱した組のJSONを読みます。ほかから取るときは、`CampaignSetFetching` を満たす別の物に差し替えます
- **外部の依存なし。** FoundationとObservationだけ。SwiftUIは `CampaignSwiftUI` の中だけです

### 型

| 型 | プレースメント（種類） | 動き | 補足 |
|---|---|---|---|
| `trial_offer` | `CampaignTemplate.TrialOffer`（modal） | `.startTrial(_:)` | カードとお試しはアプリが持つ |
| `review_ask` | `CampaignTemplate.ReviewAsk`（system） | `.requestReview(_:)` | 結果はいつも `completed`。`max_per_app_version: 1` |
| `whats_new` | `CampaignTemplate.WhatsNew`（modal） | リンクかアプリの動き | きっかけは `app_updated`。新しいバージョンの最初の起動でSDKが記録する |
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

アプリのテストでは、登録した物を `campaigns/manifest.json` と比べて確かめます。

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
| `CampaignSetFetching` | 組の取り先。`BundledCampaignSetFetcher`（アプリに同梱）かコネクタ |
| `CampaignStorage`・`CampaignClock`・`CampaignImagePrefetching` | 保存（`FileCampaignStorage`）・時刻・画像（`URLSessionImagePrefetcher`）のprotocol |
| `CampaignEventObserving` | アプリの計測が出来事を流すprotocol。エンジンはここで出来事を聞く |
| `CampaignManifest` | アプリの`campaigns/manifest.json`。アプリが登録した物と比べて確かめる |
| `CampaignContext`・`CampaignEvent` | 条件が読むビルドと端末の値と、エンジンがアプリの計測に渡す記録 |
| `.campaignPlacement(_:in:style:isBusy:content:)`（`CampaignSwiftUI`） | SwiftUIで差し込み口を出す |
| `CampaignTesting` | `FakeCampaignSetFetcher`・`FakeCampaignClock`・`InMemoryCampaignStorage`・`CampaignEventRecorder`・`FakeImagePrefetcher` |
