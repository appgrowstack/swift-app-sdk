# Paywall

アプリはプレースメントの名前を呼ぶだけ。SDKが組の決めたペイウォールを出し、買い、件の閉じ方（gate）のとおりにアプリの続きを呼ぶ。アプリが持つのはプレースメントの名前・続きの処理・本人の値（facts）・アプリの動き（action）だけ。

[English](paywall.md)

## product

| product | 中身 | 頼る物 |
|---|---|---|
| `CampaignCore` | `Paywall`・`PaywallOutcome`・`PaywallPreview`・`PaywallRules`・`ScreenFlow`・`OfferWindows`・`OfferWindowRules`・`PaywallPresenting`・`MinimalPaywallModel`・`PaywallBundledFile` | `PurchasesCore` |
| `CampaignSwiftUI` | `MinimalPaywall`（何も読めない時のネイティブのペイウォール） | `CampaignCore` |
| `CampaignWebKit` | `PaywallPresenting` としての `RemoteScreenHost` | `CampaignCore` |
| `CampaignTesting` | `FakePaywallPresenter`・`FakeOfferWindowServer` | `CampaignCore` |
| `CampaignAppGrowStack` | `stack.paywall(...)`・`stack.offerWindows()`・`AppGrowStackOfferWindowServer`・`AppGrowStack.bundledCampaigns()` | `AppGrowStackCore` |

## プレースメントの呼び方

```swift
let purchases = stack.purchases(.storeKit, catalog: { catalog })
let host = stack.remoteScreenHost(purchases: purchases, record: record)
let paywall = stack.paywall(runtime: runtime, host: host, purchases: purchases, record: record)

paywall.register("feature_locked") { openInsights() }
let outcome = await paywall.recommend("onboarding_end")
let opened = await paywall.open("settings")
let preview = await paywall.presentationResult("onboarding_end")
```

`register`はgateが許す時に続きを呼ぶ。`recommend` はアプリから勧めるペイウォール（オンボーディングの終わり・上限に来た時）に使う。キャンペーンの条件と上限に従い、`PaywallOutcome`（`entitled`・`purchased`・`restored`・`closed`・`skipped`）を返す。`skipped` は何も出さなかったこと（当たる件が無い時と、画面を時間のうちに出せなかった時）。`open` は本人がタップして開くペイウォール（「プランを見る」・ロックした機能）に使い、何も出さずに終わらない。条件で何も選ばれない時は、そのプレースメントの件を条件なしで出し、それも無ければ閉じられる最小のペイウォールを出す。返すのは `PaywallOpenOutcome`（`entitled`・`purchased`・`restored`・`closed`・`unavailable`）で、`skipped` は無い。選んだ画面を時間のうちに出せない時も最小のペイウォールを出し、それも出せなければ`unavailable`を返す。`open` が出す最小のペイウォールには、いつも×が付く。`closed`は、画面が1度出て、終わった事を表す。人が閉じた時のほか、別の人に替わった時と、流れの次の画面を出せなかった時も返す。ボタンが見えた時に`prepare("settings")`を呼ぶと、`open`が出す画面を先に作る。条件に当たらない人の分も作る。ボタンの後ろは全部 `open`、それ以外は `recommend` にする。Premiumの人には出さない（`Paywall.forEntitledPlacements` のプレースメントを除く）。`gate: purchase` は買うか復元した時だけ続きを呼び、`gate: none` は閉じた時も呼ぶ。`close_button: never` は×を出さず、`if_follow_up` は閉じた後の件（`after_decline`）が当たる時だけ×を出す。出している間に権利が付いたら閉じる。自前のペイウォールを持つアプリは `reportClosed(_:)` で閉じたことを知らせる。

## 流れとオファーの期間

型screenの件は`screen`か`flow`のどちらか1つを持つ。SDKは `PaywallRules.flowStep`（共有の判定の表 `paywall/flow`）で流れを進める。段階の結果（`close`・`purchased`・`restored`・`failed`・`expired`）か、画面が `next(name)` で渡した名前で次の段階が決まる。`gate: purchase` の上に出した閉じた後の流れが買わずに終わると、元のペイウォールにオファーの帯を付けて戻り、`openOffer()` で開いているオファーの段階をもう一度開く。

`offer`を持つ段階を最初に出した時、`OfferWindows`が端末で期間を開き、`PUT /v1/pricing/offer-windows/:offer`を送る。送れなかった時は次の`sync()`で再送する。始まりは早い方を正とし、ほかの端末で開いた期間は、その人の値を読んだ時（`GET /v1/people/me`・15分に1回まで）に足し、オファーのofferingの商品を買うと期間を使用済みにする。画面のcontextには、期間が開いている間は`offer`（`id`・`state`・`ends_at`）が、×を出さない時は`closable: false`が入る。決まりは共有の判定の表`paywall/offer-window`に従う。

## 何も読めない時

前に読んだ組 → 同梱のファイル `appgrowstack-campaigns.json` → `MinimalPaywall` の順に使う。同梱のファイルの形は `{"set": <署名した組>, "bundles": {"<sha256>": "<HTML>"}}`。組の署名をアプリの公開キーで検証し、バンドルはハッシュで検証する。`MinimalPaywall` はアプリ名・Offering `default` のプラン・復元・利用規約とプライバシーポリシーのリンクだけを出し、`gate: purchase` の時と `fallback_gate` が `purchase` のプレースメントの時と、`open` でほかに出せる画面が無い時に出す。

プランごとに、ストアの名前（`PurchasePackage.displayName`）・値段と期間・今日払う額を出す。この人が使える導入価格があれば、最初の期間の値段と、その後の値段の両方を出す。更新するプランがあれば、自動で更新される事と解約の場所も出す。買い切りの商品には出さない。値段と期間は商品の情報から作る。`RevenueCatPurchasing` のように `displayName` を渡さない `StorePurchasing` では、プランの種類から作った名前（「年額プラン」）を出す。文は英語と日本語がある（`MinimalPaywallText`）。

リンクは組の `legal` を使う。組を1度も取れていない時のために、アプリのリンクを起動の時に渡す。

```swift
paywall.fallbackLegal = CampaignLegal(terms: termsURL, privacy: privacyURL)
```

組にリンクがあれば、そちらを優先する。どちらも無ければ、リンクは出さない。

`MinimalPaywall` は、指定しなければ閉じられない。買わなくても使えるアプリは、閉じられるプレースメントの名前を渡す。

```swift
paywall.closableMinimalPlacements = ["settings", "feature_locked"]
```

渡したプレースメントでは×を出す。閉じると `present` は `closed` を返し、次の処理は呼ばない。`presentationResult` は `closeButton: true` を返す。`MinimalPaywallModel` をアプリが自分で開く時は、モデルの `closable` を `true` にする。

## デバッグのメニュー

`Paywall` の `debugPlacements()`・`debugScreens()`・`presentIgnoringConditions(placement:)`・`present(screen:placement:)`・`explain(placement:)` と、`OfferWindows` の `debugOfferWindows()`・`clearOfferWindows(includingServer:)` を、デバッグのメニューが読む。

## テスト

`FakePaywallPresenter` は段階ごとに画面・流れの段階・×・オファーの帯を記録し、`end(_:)` か `purchase(_:)` で終わらせる。`FakeOfferWindowServer` はオファーの期間のAPIを手元で答える。
