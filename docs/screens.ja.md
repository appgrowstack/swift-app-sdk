# Screens

HTMLのバンドルで組んだマーケティングの画面（ペイウォール・オファー・お知らせ・ホームのカード）を、閉じ込めたWebViewでネイティブに近い手触りで出す。×・出し方・購入のシート・値段の文字はネイティブが持つ。

## Features

- **中身のsha256で名前を付けたバンドル。** 1つの画面は1つのHTML（JS・CSS・画像・動きを中に持つ）。組が届いた時に先に取り、組のsha256と同じ時だけ開く
- **閉じ込め。** `ags-screen://<sha256>/` で開き、CSPで通信を持たない。バンドルの外への移動・保存・許可・JSのダイアログを全部断る
- **ネイティブの手触り。** 画面の外で読み込み、`ready` の後にUIKitで出す。温めたWebView・最初から出るネイティブの×・文字の大きさとダークモードと「動きを減らす」と安全な範囲をCSSに渡す
- **シートのペイウォール。** `presentation: "sheet"` のペイウォールと全画面は、pageSheetのlarge（上の角が丸く、グラバーが付き、後ろの画面が少し見える）にネイティブの×を付けて出す。下へのスワイプで閉じるかは `dismiss.swipe` に従う
- **後ろの画面はそのまま。** 全画面は、SwiftUIの`fullScreenCover`と同じく、アプリの画面をウィンドウから外さずに上に重ねる。開いても閉じても、後ろの画面の`onAppear`・`onDisappear`・`.task`は動かない
- **×の側。** 画面の`close`で、ネイティブの×を文の始まりの側の上（`start`。左から右の言語は左上、アラビア語やヘブライ語など右から左の言語は右上）か、その逆（`end`）に置く。`close`が無い時は右上
- **代わりの画面。** ホストが古い・バンドルが無い・sha256が合わない・1.5秒で `ready` が来ない時は画面の `fallback`、最後はアプリの画面（`skipped`）
- **購入はネイティブ。** バンドルはパッケージの購入を頼むだけ。その人に割り当てたOfferingの物で、ストアの値段を読んだ後だけ通す。値段はストアの文字で、バンドルに書かない。組の`placement_offerings`にあるプレースメントは、その人の値段の段階の代わりにそのOfferingを売る。`products(offering:)`と`purchase(packageID:offering:)`にそのidが来る。購入の途中に来た2回目の`purchase`は同じ答えを返し、何も記録しない。2回タップしても買うのは1回で、`paywall_purchase_result`も1つだけ
- **プランの値段。** `RemoteScreenProduct`は`pricePerDay`（`price_per_day`）と、自動で更新しないパスの`period: .pass`と`passLength`（`pass_length`）を持つ。`RemoteScreenProduct.storeKit(_:packageID:passLength:)`がStoreKitから両方を埋める。自動で更新しない商品は`passLength`を渡す。値段の数（`priceAmountMicros`・`price_amount_micros`・値段の100万倍の整数）と通貨（`currencyCode`・`currency_code`・ISO 4217）も入れる。画面は、年額の行に月額×12の額を出すのに使う。RevenueCatでは`.with(priceAmountMicros: RemoteScreenProduct.micros(storeProduct.price), currencyCode: storeProduct.currencyCode)`で足す
- **ペイウォールの記録。** ペイウォールは`paywall_shown`（`nth`付き・シートが動き始めた時）・`paywall_purchase_tapped`・`paywall_purchase_result`（`sheet_s`付き）・`paywall_closed`も記録する。欄はKotlinのSDKと同じ。`source`は要求の`source`（ペイウォールを開いたきっかけ）で、無い時はプレースメントの名前。`nth`は`paywallCount:`から取る。起動をまたいで数えるならインストールの回数を渡す
- **画面ごとに持ち続ける。** `host.visible(_:source:facts:)` か、開くボタンに付けた `.remoteScreenVisible("home_trial", facts:)` が、画面の外で読み込み、CSSのアニメーションを止めて持つ。ページの値（`lang`・`region`・画面のfacts・商品・プレースメント・画面）は、ページのJSより前に `window.agsScreenContext` に置く。WebViewは画面の中身・言語・Offeringごとに3つまで持ち、出した後も捨てない。閉じるとページを止めて `{push: "reset"}` を送るので、次のタップでは読み直さずに出す。同じ画面を使う別のプレースメントも同じページを使う。factsや値段が変わったら、読み直さずに `{push: "update", context}` で送る。見えている物、次に多く出した物を残す。メモリーの警告と、新しい組で中身が変わった時に捨てる。出すまで何も記録しない。出した時の `screen_shown` は `prepared: true` を持ち、`ready_ms` は `present` から出すまでを数える。`screen_closed.seconds` は出した時から数える
- **タップの後に待たない。** `present` はすぐにシートを出す。シートが動き始めてから300msで `ready` にならないページは閉じて、アプリのペイウォールを出す（`skipped`）。そのページは次のタップのために持ち続ける。`present(_:registeredAtMs:presented:)` は `presented` を1回だけ `RemoteScreenPresented` で呼ぶ。中身は画面・`render`（`prepared`・`opened`・`fallback`）・持っている画面を使えなかった理由（`RemoteScreenHeldMiss`。`none`・`key_mismatch`・`evicted`・`stale_set`・`failed`・`not_prepared`）・fallbackの理由（`RemoteScreenFallbackReason`。`not_ready`・`failed`・`no_presenter`）と、画面ができた時・シートが動き始めた時・出しきった時。`CampaignRuntime` ではこれが `campaign_presented` になる
- **その場に置く差し込み口。** `RemoteScreenSlot` はカードや帯が `ready` になるまで高さを取らない
- **アプリの上に重ねる帯。** `presentation: "overlay"` の帯は、ウィンドウの上に滑り込み、下の画面の操作を止めず、`dismiss.after_seconds`（3〜10。既定6）で自分で閉じる。タップは帯の中の `action` を呼ぶ。その場に置く帯（`isInline`）とは `RemoteScreenSpec.isOverlay` で見分ける
- **1人ずつに合わせて組む中身。** `surface` を持つ画面は、決まった中身で始まり、サーバーがその人に合わせて組んだ中身を届いた順に受け取る。端末が送るのは `surface.send` に書いたfactsだけ。`surface.private` のfactsは名前だけを送り、値は送らない。[組んだ中身](#組んだ中身)を参照
- **依存なし。** Foundation・CryptoKit・WebKit・UIKit・SwiftUIだけ

## Quick Start

```swift
import CampaignCore
import CampaignWebKit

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

ボタンが見えている間、画面を持つ形。画面はホストの `visibleResolver` が決める（`CampaignRuntime` が入れる）。

```swift
TrialPanel(onTap: openPaywall)
    .remoteScreenVisible("home_trial", source: "home", facts: ["streak": .int(streak)])
```

## Campaign Runtime

`CampaignRuntime` は、型 `screen` のキャンペーンをタップから記録まで1つで動かす。アプリが渡すのはプレースメントの名前・名前ごとのfacts・ホストだけ。factsを読み、端末の中で決め、Offeringを選び、ホストで画面を持って出し、`campaign_shown`・`campaign_presented`・画面の終わり方を記録する。

ペイウォールを買わずに閉じたら、ランタイムが断った合図を送り、続きのプレースメントを自分で開く。
`paywall_declined`（`placement`・`campaign`・`screen`・`plan_selected`・`seconds`・`via`）の後に `after_decline`、
購入のシートを取り消していたら `paywall_purchase_abandoned`（`product`）の後に `after_abandon`、購入が失敗していたら
`paywall_purchase_failed` の後に `after_fail`。合図の引数はキャンペーンの `signal_where` に渡る。続きで買えたら `register` は
`purchased` を返す。アプリの組み込みのペイウォールは `runtime.paywallClosed(CampaignPaywallClose(…))` で閉じ方を渡すと、同じ事をする。
続きのプレースメントからさらに続きは開かない。ランタイムは断った回数を端末で数え（`campaigns.paywallDeclines`）、
画面の `facts` に `paywall_declines` があれば渡す。ページが `track("plan_selected")` を送ると、合図の `plan_selected` が入る。

- **名前ごとのfacts。** `facts.provide(_:_:)` は端末のfactsを決めるたびに読む。`facts.provide(_:cached:)` は通信の要るfacts用で、`refresh()` と `facts.invalidate(_:)` の時に読み、タップの時は持っている値を読むだけ。`invalidate` は、見えているプレースメントの持っている画面にも新しい値を送る
- **出来事の後の画面。** ランタイムが `engine.presentScreen` を入れるので、出来事の判定で選んだ画面は同じホストで `on_event` に出る。`present(_:)` は `CampaignScreenChoice` を同じように出す。端末にバンドルが無ければ `screen_failed(bundle_missing)` を記録して何も出さない（`on_event` にはアプリの画面が無い）
- **差し込み口。** `register(_:source:tappedAt:)` は `purchased`・`closed`・`skipped` で答える（キャンペーンが無い・holdout・その場に置く型・ページを開けない。アプリの画面を出す）。`source` はペイウォールを開いたきっかけ（カタログの `PaywallSource`）で、`paywall_*` の記録に全部入る。`tappedAt` はタップした時の `ContinuousClock.now` で、`campaign_presented` はここから各段階を数える
- **見えている間に持つ。** `visible(_:source:)` は記録せずに下見して画面を持つ。`hidden(_:)` で、factsが変わった時に新しい値を送るのをやめる。`.remoteScreenVisible` と `RemoteScreenSlot` も同じ実行を通る
- **値段。** `CampaignPricing` は、その人の値段の段階・割り当ての元・ストアの国・それらの読み直し方・その人の段階のペイウォールを出した時の処理を渡す。組の `placement_offerings` にあるプレースメントはそのOfferingを売る。`priceTier()` はアプリのペイウォールに使う段階
- **読み直し。** `refresh()` は値段・通信の要るfacts・組を読み直し、組から消えた画面を捨て、新しいバンドルを取る
- **試し出し。** `preview(_:)` は `CampaignEngine.preview` を入れる。コネクタが試し出しのリンクのキャンペーンを渡す（[ビルドの環境](environment.ja.md)）

```swift
import CampaignCore
import CampaignWebKit

let runtime = CampaignRuntime(engine: campaigns, screens: host, pricing: CampaignPricing(
    personTier: { savedTier }, assignmentSource: { "app_transaction" }, storefront: { await Storefront.current?.countryCode }
))
runtime.facts.provide("habit_count") { .int(habits.count) }
runtime.facts.provide("trial_eligible", cached: { .bool(await purchases.isTrialEligible()) })
await runtime.refresh()

habits.onChange { Task { await runtime.facts.invalidate(["habit_count"]) } }

TrialPanel(onTap: { tappedAt in
    Task { if await runtime.register("home_trial", source: "home", tappedAt: tappedAt) == .skipped { showBuiltInPaywall() } }
})
.task { await runtime.visible("home_trial", source: "home") }
.onDisappear { runtime.hidden("home_trial") }
```

## 組んだ中身

ホストに `surfaces:` を渡すと、`surface` を持つ画面が中身を取りに行く。`ScreenSurfaceFetching` はサーバーとの間のprotocolで、人のid・利用者のトークン・中身の流れ・中身が悪かったという報告を受け持つ。`CampaignAppGrowStack` が実装を持つ（[appgrowstack](appgrowstack.ja.md)）。`surface` の無い画面の動きは変わらない。

```swift
let host = RemoteScreenHost(
    bundles: RemoteScreenBundles(fetcher: MyBundleFetcher()),
    purchasing: MyPurchases(),
    surfaces: ScreenSurfaces(fetcher: MySurfaceFetcher()),
    record: { event in analytics.track(event.name, event.props) }
)

await runtime.prepareSurface("week_review", source: "home")
```

- **取りに行く時。** 画面を作った時に1回。画面を閉じると読むのをやめる。同じ中身が要る画面が同時に2つあっても、頼むのは1回
- **取っておく物。** 完成した中身だけを、アプリのcachesのフォルダーに置く。画面・タスク・言語・送る値・privateの名前が同じなら、頼み直さずに取っておいた中身を出す。新しい順に20個まで持つ。中身は人ごとの物で、同じ人のトークンが新しくなってもそのまま使い、人が変わったら前の人の分を消す。今の組に無い画面の分も消す
- **factsが変わった時。** `surface` を持つカードが出ている間に、画面が読むfactsが変わると、中身を組み直す。新しい中身が用意できるまで前のカードを出しておき、できたら替える。新しい値で出す物が無ければカードを消す。本人が閉じたカードは閉じたままにする。替えても、出した回数は最初の1回だけ数える。本人が閉じたら `campaign_dismissed` を記録し、`after_dismiss_days` の日数を数え始める
- **答えている間。** 画面は質問を出し、選ばれた選択肢に合わせて次の中身を組める。最初の答えから、最後の答えの30分後までは、factsが変わってもカードを組み直さない
- **設定の変更。** ホストに `applies:` を渡すと、本人がボタンをタップした時に、画面から設定を変えられる。使えるのは、ここに書いた名前と引数だけ。保存できた時だけ `.done` を返す。`apply.before` には、画面が「今の値」として見せた値が入る。今の値と違う時は `.refused` を返す。元に戻す操作は、値を入れ替えたもう1回の `apply` として届く。アプリの処理は1回のタップにつき1回だけ呼び、カードが閉じても途中で止めない。用意しただけで画面に出ていないページからは変えられない

  ```swift
  applies: [RemoteScreenAppApply("set_week_times", args: ["habit": .init(.string, required: true), "times": .init(.int, required: true)]) { apply in
      await habits.setWeekTimes(apply.args, expecting: apply.before)
  }]
  ```
- **人が替わった時。** アプリのセッションが替わった後で `host.personChanged()` を呼ぶ（`CampaignAppGrowStack` を使う時は自動で呼ばれる）。取っておいた中身を消し、読むのをやめ、`surface` を持つ画面は、用意したページを捨てて、開いていれば閉じる。出ているカードは中身を組み直す。`provide(_:cached:)` のfactsはすぐに忘れ、読み直してから、どの画面を出すかを決める（`surface` の無い画面も同じ）。待つのは3秒までで、読めなかった値は入れない。こうして閉じた画面は `closed` を返すが、その人が閉じた物としては記録せず、ペイウォールは機能を呼ばない。`surface` の無い画面はそのまま
- **失敗した時。** `surfaces:` が無い・人のidが無い・利用者のトークンが無い・断られた・圏外・20秒を超えた・1行が256KBを超えた・全体が1MBを超えた時は、画面に `failed` を渡し、決まった中身のまま出す。アプリに誤りは出さない
- **文字を大きくしている時。** `surface` を持つカードと帯は、高さの上限が端末の文字の大きさに合わせて伸びる。行の高さと行の数の両方が増えるので、ページに渡すのと同じ倍率（1倍より小さい時は1倍）を上限に2回掛ける。設定が変わったら計算し直す。下限は変わらない。`RemoteScreenSlot` は、スクロールする画面の中など、縦に伸びられる所に置く。高さを固定した枠には入れない
- **前もって用意する。** `runtime.prepareSurface(_:source:facts:)` は、プレースメントの画面が開く前に中身を組み、用意できたら `true` を返す。何も記録しない。その人が画面に着く少し前に、同じfactsで呼ぶ。ここと `.remoteScreenVisible(_:facts:)` と `RemoteScreenSlot` に渡したfactsは、`facts.provide` の値に重ねる。`register` が使うのは `facts.provide` の値だけなので、タップで開く画面が送る値は `facts.provide` で渡す
- **報告。** その人が画面から中身を報告すると、ホストが報告を送り、`screen_action` を `action: "report_surface"` で記録する

## API

主な型。

| 型 | 役割 |
|---|---|
| `CampaignRuntime`・`CampaignFacts`・`CampaignPricing`・`CampaignPlacementResult` | 型 `screen` のキャンペーンをタップから動かす・名前ごとのfacts・その人の値段・`register`の答え |
| `CampaignScreenPresenting` | 実行が画面を出すのに使うprotocol。`RemoteScreenHost` が実装する |
| `RemoteScreenHost`（`CampaignWebKit`） | リモート画面をWebViewに出し、`RemoteScreenResult`で答える。アプリが下の画面を閉じて一緒に消えた時は`closed`、購入の途中だった時は購入の結果を返す。断ったとは数えず、続きの画面も出さない |
| `RemoteScreenRequest`・`RemoteScreenResult`・`RemoteScreenSpec` | 何を出すか・どう終わったか・組が書く画面 |
| `RemoteScreenBundles`・`RemoteScreenBundleFetching`・`RemoteScreenBundleStore` | sha256で取って端末に持つバンドル（`FileRemoteScreenBundleStore`） |
| `RemoteScreenPurchasing` | ホストが買う・戻すのに使うprotocol。アプリの課金のコードが実装する |
| `ScreenSurfaces`・`ScreenSurfaceFetching`・`ScreenSurfaceStore` | 1人ずつに合わせて組む中身。同時に1回だけ頼む・サーバーとの間のprotocol・完成した中身の保存先（`FileScreenSurfaceStore`） |
| `ScreenSurfaceStreamReader` | 中身のAG-UIの流れをバイトから読む |
| `RemoteScreenEvent` | ホストがアプリの計測に渡す記録 |
| `CampaignTesting` | `MemoryRemoteScreenBundleStore`・`FakeRemoteScreenBundleFetcher`・`FakeRemoteScreenPurchasing`・`RecordingRemoteScreenSink`・`FakeScreenSurfaceFetcher`・`MemoryScreenSurfaceStore` |
