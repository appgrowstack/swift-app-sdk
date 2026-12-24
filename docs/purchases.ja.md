# Purchases and entitlements

購入・復元・「この人はPremiumか」の答えを、SDKが1か所で持つ。アプリはストアの実装を1つ選び、マニフェストから商品の並びを作り、`EntitlementResolver` の `Entitlement` を読む。

[English](purchases.md)

## product

| product | 中身 | 頼る物 |
|---|---|---|
| `PurchasesCore` | `StorePurchasing`・`Purchasing`・購入の型・`PurchaseCatalog`・`Entitlement`・`EntitlementRules`・`EntitlementResolver` | 無し |
| `PurchasesStoreKit` | `StoreKitPurchasing`・`Purchasing.storeKit`（StoreKit 2。既定） | `PurchasesCore` |
| `PurchasesRevenueCat` | `RevenueCatPurchasing`・`Purchasing.revenueCat(apiKey:)`（まだRevenueCatで買うアプリ用） | `PurchasesCore`・RevenueCat |
| `PurchasesTesting` | `FakePurchasing`・`FakeEntitlementServer`・`FakeEntitlementOverriding` | `PurchasesCore` |
| `PurchasesAppGrowStack` | `stack.purchases(...)`・サーバーへのつなぎ・オファーの署名・保存するキャッシュ | `AppGrowStackCore` |

1つのアプリで使う実装は1つだけ。RevenueCatに頼るのは `PurchasesRevenueCat` だけ。

## 商品の一覧

商品の一覧はアプリのマニフェストの `paywall` のオブジェクト。Offeringごとに、ペイウォールに出す順で商品を書く。商品にはApp Storeの商品（`ios`）と、Playの商品とベースプラン（`android`）を書く。

```swift
let catalog = try PurchaseCatalog(json: paywallJSON)
let offering = try await purchasing.offering("annual_offer")
```

`offering(_:)` は、Offeringが一覧に無い時と、ストアにその商品が1つも無い時に `PurchaseFailure.productNotFound` を投げる。`RevenueCatPurchasing` は名前を指定したRevenueCatのOfferingだけを読み、currentに落とさない。`PurchasePackage` はOffering・プラン・ストアの値段・導入価格と、この人が使えるか（`introEligible`）を持つ。

## 買う・戻す

```swift
let purchases = stack.purchases(.storeKit, catalog: { catalog })
let entitlements = purchases.entitlements
entitlements.start()

let outcome = await entitlements.purchase(offering.packages[0], option: nil)
let restored = await entitlements.restore()
```

| 結果 | 値 |
|---|---|
| `PurchaseOutcome` | `purchased(StoreTransaction)`・`cancelled`・`pending`・`failed(PurchaseFailure)` |
| `RestoreOutcome` | `restored([StoreTransaction])`・`nothingToRestore`・`failed(PurchaseFailure)` |
| `PurchaseFailure` | `storeUnavailable`・`productNotFound`・`notAllowed`・`network`・`verification`・`alreadyOwned`・`store(code:)` |

`StoreKitPurchasing` はinstall_idを `appAccountToken` に入れ、確認できた取引だけを買えた事にし（ほかは `failed(.verification)`）、確認した直後に取引を終える。`PurchaseOption.promotional` はサーバーにオファーの署名を頼む。`winBack` はiOS 18から戻ってきた人向けのオファーを使う。復元は `AppStore.sync()` を呼ぶので、ボタンのタップの時だけ呼ぶ。

## 権利の答え

```swift
let answer = await entitlements.ready(timeout: .milliseconds(1500))
if answer?.isPremium == true { openInsights() }

for await next in entitlements.updates { render(next) }
```

`Entitlement` は `isPremium`・`state`（`active`・`grace`・`billingRetry`・`expired`・`revoked`・`none`）・`productID`・`plan`・`expiresAt`・`willRenew`・`source`・`checkedAt` を持つ。`source` は `store`（サーバーが知る購入）・`grant`（アプリの付与か遠隔の付与。`grant` に中身）・`override`（デバッグの上書き）・`local`（サーバーに届かず、ストアで決めた）。

次の順に決める。

1. `EntitlementOverriding` の上書きを読める時は、それを返す
2. 15分以内に読んだサーバーの答え（15分ちょうどを含む）があれば、それを使う
3. 無ければサーバーを読み、答えを保存する。`AppGrowStackEntitlementServer`は`stack.me`を読む。グループ・値段の段階・権利・オファーの期間を1つの要求で読むので、アプリのほかの所が読んだばかりの答えも使う
4. サーバーに届かない時は、保存した答えをその期限まで使う
5. どの場合も、ストアだけの答え（`Transaction.currentEntitlements`）がPremiumなら、答えをPremiumにする

読み直すのは、始めた時・保存した答えが15分より古い状態で前面に戻った時・購入と復元の後・取引が届いた時。送れなかった取引は端末に溜め（50件まで。古い物から捨てる）、次に始めた時と前面に戻った時に送る。`updates` と `entitlement_changed` のイベントは、答えが変わった時だけ出る。最初の答えが出るまで、`current` はPremiumでなく、`state` は `none`・`source` は `local`・`checkedAt` は `nil`。`ready(timeout:)` は最初の答えを待ち、時間が過ぎたら `nil` を返す。`forget()` は保存した答えと送れなかった取引を消す。

自分で作る`EntitlementServer`に要るのは`read()`と`send(_:)`だけ。ほかの所でも権利を読むなら`latest`と`changes()`を渡すと、読み直さずにその答えを使う。

## テスト

```swift
let purchasing = FakePurchasing(offerings: [offering], purchaseOutcome: nil)
let server = FakeEntitlementServer(answer: nil)
let entitlements = EntitlementResolver(purchasing: purchasing, server: server, catalog: { catalog })
```

`FakePurchasing` は `purchases` と `restores` を記録し、`purchaseOutcome` を決めなければ買えた取引を返し、`emit(_:)` で取引を流す。答えの無い `FakeEntitlementServer` は、届かないサーバーと同じに動く。
