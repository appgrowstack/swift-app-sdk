# デバッグのメニュー

全部のアプリで1つのデバッグのメニュー。権利の上書き・件と画面を条件なしで出す・オンボーディングのやり直し・時計を進める・SDKの状態を読む。アプリは消す項目と起動のシナリオを登録するだけ。

[English](debug.md)

## productの一覧

| product | 中身 | 依存 |
|---|---|---|
| `DebugCore` | `DebugMenu`・`DebugVisibility`・`DebugOverrides`・`DebugReset`・`DebugScenario`・`DebugClockRules`・`DebugLaunch`・`DebugExport`・ポートの`DebugConnection`・`DebugPaywallPresenting`・`DebugOfferClearing` | `AppEnvironment` |
| `DebugSwiftUI` | `DebugMenuView`・`.debugMenu(_:)`・`.debugMenuTrigger(_:)` | `DebugCore` |
| `DebugAppGrowStack` | `stack.debugMenu(...)`・`AppGrowStackDebug`・権利の上書き・模擬の購入・計測の記録・`context.debug` | `AppGrowStackCore` |

## 組み込み

```swift
let debug = stack.debugMenu(
    resets: [
        DebugReset(id: DebugReset.onboarding, title: "Onboarding") { await onboarding.reset() },
        DebugReset(id: "records", title: "Records") { await records.eraseAll() }
    ],
    scenarios: [
        DebugScenario(id: "offer_step", title: "Offer step") { context in await Scenarios.offerStep(context) }
    ]
)
let analytics = debug.recording(AnalyticsBatchSink(app: "my_app", endpoint: endpoint, debug: debug.envelopeDebug))
let purchases = stack.purchases(debug.purchasing(.storeKit), catalog: { catalog }, overriding: debug.entitlementOverriding)
debug.connect(purchases: purchases, catalog: { catalog }, campaigns: campaigns, config: config)

RootView()
    .debugMenu(debug)

Text(appVersion)
    .debugMenuTrigger(debug)

.onOpenURL { url in if debug.handle(url) { return } }
```

メニューで選んだ取得先を使うには、stackを`DebugMenu.server(.production)`で作る（開発のビルドだけ）。`CampaignEngine`の`clock`に`stack.campaignClock`を渡すと、件の判定が進めた時計に従う。ペイウォールとオファーの期間は、ポートの`DebugPaywallPresenting`・`DebugOfferClearing`を通して`connect(paywall:offers:)`でつなぐ。

## 出す相手

| ビルド | 環境の理由 | マーク無し | マーク有り（`internal_owner`・`internal_tester`） |
|---|---|---|---|
| 開発 | `debug_build`・`simulator`・`xcode`・`development_signed`・`debuggable` | 全部 | 全部 |
| テストの配布 | `testflight`・`play_test` | 読む | 読む・上書き |
| ストア | `app_store`・`play_store`・`sideloaded` | 何も出さない（開かない） | 読む |

上書きの組を出せない間は、保存した上書きを読まない。TestFlightで上書きしても、App Storeのビルドでは使われない。メニューは開くたびにグループと権利を読み直す。開き方は、振る（開発とテストの配布）・`.debugMenuTrigger`を7回タップ（ストアのビルドはマーク有りだけ）・リンク`https://<domain>/app/debug`・起動の引数`-AppGrowStackDebug`（開発のビルド）。共通の判定の表`debug/visibility`に従う。

## 項目

メニューはiOSの設定アプリと同じ作りにした。1項目1行で、左に色の付いたアイコン、右に今の値を出す。一番上の行に今変えている物を出し（「テスト用に変更中: Premium・日付 +3日」か「変更なし」）、アプリの画面の上には何も出さない。並びは使う頻度の順で、idと並びはSwiftとKotlinで同じ（`DebugItems`・`DebugSection`）。`debug.purchase.refund` だけはiOSにしか無い。

| 区切り | id | 出る文言（日本語・英語） | 組 | 中身 |
|---|---|---|---|---|
| よく使う | `debug.entitlement.override` | 課金の状態・Subscription status | 上書き | 変えない・Premium・無料・期限切れとプラン |
|  | `debug.reset.onboarding` | オンボーディングをやり直す・Redo onboarding | 上書き | アプリがオンボーディングの消す項目を登録した時だけ。`first_launch`と`campaign.counts`も消す |
|  | `debug.clock.offset` | アプリの日付を進める・Move the app's date | 上書き | +1時間・+1日・+7日・+30日・日時を選ぶ・今日に戻す |
|  | `debug.purchase.simulate` | お金を払わずに購入を試す・Test purchases without paying | 上書き | 購入と復元はストアを呼ばずに結果を聞く |
|  | `debug.purchase.refund` | サンドボックスの返金を頼む・Ask for a sandbox refund | 上書き | iOSだけ。`connect(purchases:)` の後に出る。サンドボックスで買い、まだ返金していない一番新しい購入について、Appleの返金の画面を開く。答え（頼んだ・やめた・もう頼んである・失敗した・返金できる購入が無い）を右に出す。Appleが返金したかは、後で分かる。終えた使い切りの商品は、`Info.plist`の`SKIncludeConsumableInAppPurchaseHistory`を入れていなければ見つからない。全部消しても返金は頼まない |
|  | `debug.experiment.pin` | A/Bテストの案を選ぶ・Choose A/B test variants | 上書き | 実験ごとに案を1つ選ぶ |
|  | `debug.reset.overrides` | テスト用の変更を全部戻す・Undo all test changes | 上書き | メニューで変えた物を全部消す |
| 条件を無視して画面を出す | `debug.present.placement` | 場面を選んで出す・Show by placement | 上書き | 条件と上限を無視して、その場所で選ばれる件を出す |
|  | `debug.present.screen` | 画面を選んで出す・Show a screen | 上書き | 選んだ場所の値で画面を出す |
|  | `debug.present.campaign` | キャンペーンを選んで出す・Show a campaign | 上書き | 件、または流れの1段階を出す |
|  | `debug.present.link` | リンクを入れて開く・Open from a link | 上書き | `/app/preview/`のリンクを開く |
| 消す | `debug.reset.<id>` | <title>を消す・Erase <title> | 上書き | アプリの消す項目（titleは名詞で書く） |
|  | `debug.offers.clear` | オファーを全部やり直す・Reset all offers | 上書き | オファーの期間とオファーの件の回数を消す |
|  | `debug.reset.campaign.counts` | 画面を出した回数を消す・Erase screen show counts | 上書き |  |
|  | `debug.reset.first_launch` | 初めて開いた日を消す・Erase the first open date | 上書き |  |
|  | `debug.reset.campaign.sides` | A/Bテストの振り分けを消す・Erase A/B test groups | 上書き | holdoutの側と実験の割り当て |
|  | `debug.reset.offers` | オファーの残り期間を消す・Erase offer timers | 上書き |  |
|  | `debug.reset.entitlement.cache` | 保存した購入の確認を消す・Erase the saved purchase check | 上書き | 権利のキャッシュと送っていない取引 |
|  | `debug.reset.campaign.set` | サーバーから読んだ設定を消す・Erase settings from the server | 上書き | 手元の組とバンドル |
|  | `debug.reset.everything` | 全部消して最初から・Erase everything and start over | 上書き | 全部消し、install idを作り直してアプリを閉じる |
| この端末 | `debug.internal_device` | この端末を集計から外す・Leave this device out of analytics | 読む |  |
|  | `debug.export` | 今の状態をまとめてコピー・Copy the current state | 読む | 板・変更・直近20回の跡・直近50件のイベントを1つのJSON（`DebugExport`）にする |
| 中身を見る | `debug.board.entitlement` | 課金の状態の詳細・Subscription details | 読む | 権利の全部の項目・ストアだけの答え・遠隔の付与 |
|  | `debug.board.traces` | 画面を出した・出さなかった理由・Why a screen showed or not | 読む | 直近20回の判定の跡 |
|  | `debug.board.explain` | 今どの画面が出るか・Which screen would show now | 読む | 出さず記録もせずに判定だけ回す |
|  | `debug.board.events` | 送ったイベント・Sent events | 読む | 直近50件のイベント |
|  | `debug.board.campaigns` | キャンペーンの一覧・Campaigns | 読む |  |
|  | `debug.board.offers` | オファーの残り期間・Offer timers | 読む |  |
|  | `debug.board.set` | サーバーから読んだ設定・Settings from the server | 読む | 組のバージョン・読み方・時刻・ETag |
|  | `debug.board.sessions` | 操作の録画の状態・Session recording | 読む | 行動の記録を入れた時だけ |
|  | `debug.board.state` | アプリと端末の情報・App and device | 読む | ビルド・SDKのバージョン・id・マーク・グループ・時計の差・サーバー |
| 開発用 | `debug.source` | 接続先のサーバー・Server | 開発だけ | 本番・ステージング・手元。切り替えるとアプリを閉じる |
|  | `debug.scenario.<id>` | （シナリオのtitle）・(the scenario's title) | 開発だけ | アプリのシナリオ |

## 時計・シナリオ・計測

`stack.clock`はSDKの1つの時計。`stack.clock.now()`は端末の時刻にメニューの差を足す。アプリの日数にも使う。送るイベントの時刻は本当の時刻のまま。`DebugClockRules`は共通の判定の表`debug/clock`に従う。

```swift
let today = stack.clock.now()
```

シナリオは開発のビルドだけで動く。メニューから（その後アプリを閉じる）、`-AppGrowStackScenario <id>`、環境の値`APPGROWSTACK_SCENARIO`で起こす。`DebugScenarioContext`は`fixClock(at:)`・`overrideEntitlement(_:)`・`simulatePurchases(_:)`・`isolate()`を持つ。

上書きか模擬の購入が有効な間は、メニューの一番上の行にそれを出す（`DebugMenu.summary`・`isChanged`）。アプリの画面の上には何も出さない。全部のイベントの封筒に上書きの種類と`clock_offset_s`の`context.debug`を付ける。メニューは`debug_menu_opened`・`debug_override_changed`・`debug_reset`・`debug_scenario_applied`を送る。
