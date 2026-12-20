# デバッグのメニュー

全部のアプリで1つのデバッグのメニュー。権利の上書き・件と画面を条件なしで出す・オンボーディングのやり直し・時計を進める・SDKの状態を読む。アプリは消す項目と起動のシナリオを登録するだけ。

[English](debug.md)

## productの一覧

| product | 中身 | 依存 |
|---|---|---|
| `DebugCore` | `DebugMenu`・`DebugVisibility`・`DebugOverrides`・`DebugReset`・`DebugScenario`・`DebugClockRules`・`DebugLaunch`・`DebugExport`・ポートの`DebugConnection`・`DebugPaywallPresenting`・`DebugOfferClearing` | `AppEnvironment` |
| `DebugSwiftUI` | `DebugMenuView`・`DebugBanner`・`.debugMenu(_:)`・`.debugMenuTrigger(_:)` | `DebugCore` |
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

| 組 | 項目 |
|---|---|
| 読む | `debug.board.state`・`debug.board.entitlement`・`debug.board.set`・`debug.board.campaigns`・`debug.board.traces`・`debug.board.explain`・`debug.board.events`・`debug.board.sessions`・`debug.board.offers`・`debug.export`・`debug.internal_device` |
| 上書き | `debug.entitlement.override`・`debug.purchase.simulate`・`debug.present.placement`・`debug.present.campaign`・`debug.present.screen`・`debug.present.link`・`debug.reset.<id>`・`debug.reset.everything`・`debug.clock.offset`・`debug.experiment.pin`・`debug.offers.clear` |
| 開発だけ | `debug.source`・`debug.scenario.<id>` |

SDKが消すのは`campaign.counts`・`campaign.sides`・`campaign.set`・`entitlement.cache`・`offers`・`first_launch`・`overrides`。アプリが`DebugReset.onboarding`を登録すると、オンボーディングのやり直しで`first_launch`と`campaign.counts`も消す。`debug.reset.everything`は全部を消し、install_idを作り直してアプリを閉じる。`debug.export`は板・上書き・直近20回の跡・直近50件のイベントを1つのJSON（`DebugExport`）にしてコピーする。

## 時計・シナリオ・計測

`stack.clock`はSDKの1つの時計。`stack.clock.now()`は端末の時刻にメニューの差を足す。アプリの日数にも使う。送るイベントの時刻は本当の時刻のまま。`DebugClockRules`は共通の判定の表`debug/clock`に従う。

```swift
let today = stack.clock.now()
```

シナリオは開発のビルドだけで動く。メニューから（その後アプリを閉じる）、`-AppGrowStackScenario <id>`、環境の値`APPGROWSTACK_SCENARIO`で起こす。`DebugScenarioContext`は`fixClock(at:)`・`overrideEntitlement(_:)`・`simulatePurchases(_:)`・`isolate()`・`hideBanner()`を持つ。

上書きか模擬の購入が有効な間は、全部の画面の上に帯を出し（`.debugMenu(_:)`はアプリの画面を帯の高さ`DebugBanner.height`だけ下げるので、帯は中身に重ならない。撮影のシナリオでは`DebugScenarioContext.hideBanner()`で消す）、全部のイベントの封筒に上書きの種類と`clock_offset_s`の`context.debug`を付ける。メニューは`debug_menu_opened`・`debug_override_changed`・`debug_reset`・`debug_scenario_applied`を送る。
