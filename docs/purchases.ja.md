# Purchases and entitlements

購入・復元・「この人はPremiumか」の答えを、SDKが1か所で持つ。アプリはストアの実装を1つ選び、マニフェストから商品の並びを作り、`EntitlementResolver` の `Entitlement` を読む。

[English](purchases.md)

## product

| product | 中身 | 頼る物 |
|---|---|---|
| `PurchasesCore` | `StorePurchasing`・`Purchasing`・購入の型・`PurchaseCatalog`・`Entitlement`・`EntitlementRules`・`EntitlementResolver`・`AppEntitlementReading` | 無し |
| `PurchasesStoreKit` | `StoreKitPurchasing`・`Purchasing.storeKit`（StoreKit 2。既定） | `PurchasesCore` |
| `PurchasesRevenueCat` | `RevenueCatPurchasing`・`Purchasing.revenueCat(apiKey:)`（まだRevenueCatで買うアプリ用） | `PurchasesCore`・RevenueCat |
| `PurchasesTesting` | `FakePurchasing`・`FakeEntitlementServer`・`FakeEntitlementOverriding`・`FakeAppEntitlement`・`StorePurchasingConformance` | `PurchasesCore` |
| `PurchasesAppGrowStack` | `stack.purchases(...)`・サーバーへのつなぎ・オファーの署名・保存するキャッシュ | `AppGrowStackCore` |

1つのアプリで使う実装は1つだけ。RevenueCatに頼るのは `PurchasesRevenueCat` だけ。

## 商品の一覧

商品の一覧はアプリのマニフェストの `paywall` のオブジェクト。Offeringごとに、ペイウォールに出す順で商品を書く。商品にはApp Storeの商品（`ios`）と、Playの商品とベースプラン（`android`）を書く。

```swift
let catalog = try PurchaseCatalog(json: paywallJSON)
let offering = try await purchasing.offering("annual_offer")
```

`offering(_:)` は、Offeringが一覧に無い時と、ストアにその商品が1つも無い時に `PurchaseFailure.productNotFound` を投げる。`RevenueCatPurchasing` は名前を指定したRevenueCatのOfferingだけを読み、currentに落とさない。`PurchasePackage` はOffering・プラン・ストアの値段・ストアの名前（`displayName`）・導入価格と、この人が使えるか（`introEligible`）を持つ。

`StoreKitPurchasing` は、`introEligible` についてのApp Storeの最初の返事を待つ。数秒かかることがある。StoreKitの返事は「使える」か「使えない」だけで、調べられなかった事は伝わらない。そのため「使えない」はOfferingを読むたびに聞き直す。聞き直す時に待つのは1秒までで、過ぎたら前の「使えない」を返す。後から届いた「使える」は、次に読んだ時に使う。「使える」は、購入・復元・新しい取引があるまで覚えておく。その後は「使えない」と同じ扱いにして、同じように聞き直す。案内を出す直前にOfferingを読み直し、`introEligible` をアプリの中に残さない。

### 期間のある買い切り

パスは1回買い、決まった長さで終わる。ストアは終わる日を返さないので、マニフェストの`paywall`で、パスごとに`pass_length`を書く。

```json
{ "id": "pass_30d", "plan": "pass", "ios": "app_pass_30d", "android": { "product": "app_pass_30d" }, "pass_length": { "unit": "day", "count": 30 } }
```

パスは、購入の時刻からその長さが過ぎると終わる。有効な間に買い足したパスは前のパスの終わりから始まるので、日数が足される。返金されたパスの日数は減る。サーバーと同じで、商品が違うパスも合わせて数える。長さを書いていないパスはPremiumにしない。期限の無いPremiumとして扱うことはない。`PurchasePackage.passLength` で長さを画面に渡す。

デバッグのビルドでは、長さの無いパスが一覧にあると `Purchasing.storeKit` がアプリを止める。`Purchasing.revenueCat` は、iOSのパスが1つでもあれば止める。RevenueCatはパスの終わりを返さないから。止まった時の文に商品の名前が出る。リリースのビルドは止めない。

### 使い切りの商品

席のように何度でも買う商品は、`plan` を `consumable` にする。

```json
{ "id": "seat", "plan": "consumable", "ios": "app_seat", "android": { "product": "app_seat" } }
```

買ってもPremiumにならず、ペイウォールにも出ない。自分の画面で `offering(_:)` を読み、`EntitlementResolver` の `purchase(_:)` で売る。`finish(_:)` を呼ぶのは、サーバーが購入を受け取った後だけ。送れなかった購入は端末に残し、次に始めた時・前面に戻った時・同じ商品をもう一度買う前に送る。サーバーが断った購入は終えずに残し、アプリの次のバージョンでもう一度送る。ストアが取り消した購入（`purchase_gone`）と、サーバーが受け取らないテストの購入（`test_store`）は終える。

終えていない購入がある商品をもう一度買うと、`purchase` は `.failed(.alreadyOwned)` を返す。App Storeが、課金せずに同じ購入をもう一度渡すため。同じ端末を使った別の人の購入が残っている時も同じで、その購入は買った人の分としてだけ送る。この時は、前の購入を処理中だと画面で伝える。`forget()` を呼んだ後は、残っている購入をその時の人の分として送る。

アプリのサーバーは、RPC `purchases` で購入を1件ずつ数える。買った `StoreTransaction` の `originalID` が、そこの `original_transaction_id` になる。`purchase` は、送り終わるか送れなかった後に返る。その後にサーバーに聞き、まだ無ければ後でもう一度聞く。`StoreKitPurchasing` を使う。`RevenueCatPurchasing` では、RevenueCatが自分で購入を終える。

### 年額の月払い

App Store Connectで年額の商品に12か月の約束の月払いのプランがあると、年額の商品に `commitment` が入る。1回の値段・回数・合計を持つ。`commitment.packageID`（`12mo_commitment`）の商品で買う。

```swift
if let commitment = offering.package("$rc_annual")?.commitment, let monthly = offering.package(commitment.packageID) {
    show(monthly.price, times: commitment.installments, total: commitment.totalPrice)
    let outcome = await entitlements.purchase(monthly, option: nil)
}
```

`PurchasesStoreKit` はiOS 26.4から読んで売る。それより古いOSでは `commitment` が `nil` になり、月払いの商品を買うと `failed(.notAllowed)` を返す。普通の年額や月額として売ることはない。`PurchaseOption` とは一緒に使えない。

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

`StoreKitPurchasing` はinstall_idを `appAccountToken` に入れ、確認できた取引だけを買えた事にし（ほかは `failed(.verification)`）。`EntitlementResolver` は、取引を端末に保存し、`finish(_:)` で終えてから送る。使い切りの商品だけは、サーバーが受け取った後に終える。使わずに買う時は、買った物を渡した後に `finish(_:)` を呼ぶ。購入の途中の2回目の購入は、画面を出さずに `cancelled` を返す。`PurchaseOption.promotional` はサーバーにオファーの署名を頼む。`winBack` はiOS 18から戻ってきた人向けのオファーを使う。復元は `AppStore.sync()` を呼ぶので、ボタンのタップの時だけ呼ぶ。

復元は、一覧から外した商品も含めてApple Accountの取引を全部送り、答えがPremiumなら `restored` を返す。送れない物が残った時は `failed(.network)` を返す。

## 権利の答え

```swift
let answer = await entitlements.ready(timeout: .milliseconds(1500))
if answer?.isPremium == true { openInsights() }

for await next in entitlements.updates { render(next) }
```

`Entitlement` は `isPremium`・`state`（`active`・`grace`・`billingRetry`・`expired`・`revoked`・`none`）・`productID`・`plan`・`expiresAt`・`willRenew`・`source`・`checkedAt` を持つ。`source` は `store`（サーバーが知る購入）・`grant`（アプリの付与か遠隔の付与。`grant` に中身）・`override`（デバッグの上書き）・`local`（サーバーに届かず、ストアで決めた）。

次の順に決める。

1. `EntitlementOverriding` の上書きを読める時は、それを返す
2. 15分以内に読んだサーバーの答え（15分ちょうどを含む）があれば、それを使う。期限が過ぎた答えと、読んだ時刻が端末の時計より先の答えは使わない
3. 無ければサーバーを読み、答えを保存する。`AppGrowStackEntitlementServer`は`stack.me`を読む。グループ・値段の段階・権利・オファーの期間を1つの要求で読むので、アプリのほかの所が読んだばかりの答えも使う
4. サーバーに届かない時は、保存した答えをその期限まで使う。購読は、その後も`grace`の長さだけ使う
5. どの場合も、ストアだけの答え（`Transaction.currentEntitlements`）がPremiumなら、答えをPremiumにする

読み直すのは、始めた時・保存した答えが15分より古い状態で前面に戻った時・購入と復元の後・取引が届いた時。送れなかった取引は端末に溜め、次に始めた時・前面に戻った時・読み直す時に送る。サーバーは1件ごとに答える。断られた物は理由と一緒に `purchase_rejected` として記録し、復元するまで送らない。ただし、アプリかSDKのバージョンが変わった時は、買った人の購入として1回だけ再送する。理由が `purchase_gone` か `test_store` の物は再送しない。サインインした人が替わっても同じ。1つの購入を記録するのは1回だけ。支払いの途中などで、サーバーが後でと答えた物は残し、アプリを開くたびに1回送る。これが残っていても復元は失敗にしない。サーバーがストアに届かなかった時だけ失敗にする。取引は20件ずつ送る。1つのリクエストが失敗しても残りは送り、失敗した分だけを残す。通信できない時は全部を残す。`updates` と `entitlement_changed` のイベントは、答えが変わった時だけ出る。ストアがPremiumと答えた時と、期限の残っている保存した答え（サーバーかアプリの権利）がPremiumの時は、それを最初の答えにし、サーバーの答えで直す。保存した答えが返金なら、先にサーバーに聞く。Premiumでなかった人が買った時は、購入を送る前にPremiumにし、`start()` の後の `purchase` はその時に返る。`refresh()` は送り終わるまで待つ。購入の前から通信が続いていた時は、`purchase` はその通信を待つ。最初の答えが出るまで、`current` はPremiumでなく、`state` は `none`・`source` は `local`・`checkedAt` は `nil`。`ready(timeout:)` は最初の答えを待ち、時間が過ぎたら `nil` を返す。`forget()` は保存した答えと送れなかった取引を消し、`current` と `updates` を最初の答えが出る前に戻す。`ready(timeout:)` はもう一度待つので、次の答えは `foreground()` で読む。通信の途中でもすぐに戻し、その通信の答えは捨てる。別の人がサインインした時は、サーバーに聞く前に前の人のPremiumを終える。端末のストアがPremiumと答える時は続ける。

`start()` の後は、アプリを開いたままでも、答えの期限と猶予の終わりにストアとサーバーを読み直す。新しい答えが届くまでPremiumのままにする。購読の更新がまだ届いていなければ、期限の30秒後にもう一度読んでから決める。それまでは`foreground()`・`refresh()`・取引の後もPremiumのままにする。そこで終わり、まだ更新がありうる時は、15分後に1回だけ読み直す。返金・人の替わり・起動した時の最初の答えは待たない。期限が過ぎたままの答えが続く間は、15分に1回だけ読む。`stop()` で予約を消す。

### 猶予と、アプリが知る権利

```swift
let purchases = stack.purchases(.storeKit, catalog: { catalog }, app: FamilyEntitlement(), grace: 7 * 86_400)

struct FamilyEntitlement: AppEntitlementReading {
    func appEntitlement() async -> AppEntitlement {
        guard let family = try? await api.family() else { return .unavailable }
        return family.isPremium ? .granted(reason: "family", until: family.until) : .none
    }
}
```

App Storeが支払いの失敗の後に請求をやり直す猶予の間は、`gracePeriodExpirationDate` までPremiumのままにし、`state` を `grace` にする。サーバーの答えの期限（`grace_until`）も同じように使う。年額の月払いに、この猶予は無い。

`grace` は、新しい答えを読めない時に、購読を `grace_until`（無ければ `expiresAt`）の後もその長さだけPremiumにする。`state` は `grace` になる。渡さなければ3日。更新の日に圏外の人も、Premiumのままになる。終わった・取り消されたという答えはすぐに信じる。購入が返金されたとApp Storeが端末に知らせた時は、圏外でも猶予をすぐに終える。購入がストアの一覧から消えただけなら、更新が遅れている時と見分けられないので、猶予を続ける。同じ商品を自分と家族の共有の両方で持っていた人は、どちらの返金か決められないので、猶予を続ける。返金で終えた後も、猶予の長さの間は30秒後と15分ごとに読み直し、遅れて届いた更新を見つける。自分で作った `StorePurchasing` は、`latestTransaction(productID:)` で返金を伝える。別の `StorePurchasing` を包む時は、`latestTransaction(productID:)` と `accountID()` を中の物に渡す。更新しない購読とパスに猶予は無い。

`app` は、家族から来る権利のように、アプリのサーバーだけが知る権利を足す。サーバーとストアのどちらもPremiumでない時だけ読み、答えを15分のあいだ保存する。`unavailable` の時は、前の答えをその `until` まで使う。結果は `source` が `grant`、`grant.kind` が `app` になる。

### 人が替わった時

```swift
let session = try await signIn()
if let person = session.person { stack.adopt(person) }
await purchases.entitlements.foreground()
```

購入はApple Accountの物なので、ストアへのログインは無く、購入と復元の前の確認も無い。スタックの人が替わると（`stack.adopt(_:)` か `stack.forgetPerson()`）、前の人の保存した答えを消し、このApple Accountの購入をもう一度送り、新しい人の権利を読む。リクエストには、スタックの人を `AppGrowStack-Person` として付ける（`adopt` したID。`forgetPerson()` の後は `none`）。人の決まった購入が別の人に移るのは、その人がアプリの中で復元するか買った時だけ。起動・前面に戻った時・サインインでは移らない。だから、1つのApple Accountを2人で使っていても、購入の人は入れ替わらない。サインインした別の人も、この端末ではPremiumになる。送った購入でサーバーが答えるため。アプリのサーバーとその人のほかの端末では、復元するまでPremiumにならない。サインインの無いアプリを入れ直した時も同じ。サインアウト中の復元は、後からサインインした人の復元にはしない。`start()` を呼んであれば自動で行う。次の画面で答えを待つ時は `foreground()` を呼ぶ。人がサインインしている間に送れなかった購入は、同じ人が戻るまで待ち、ほかの人の購入としては送らない。ほかの人に移すのは、その人に統合されたとサーバーが答えた時だけ。`adopt(_:)`に渡すidentityの`mergedFrom`が、統合された人のID。ほかにも待っている人がいれば、起動した時とidentityを受けた後に`POST /v1/people/me/merges`で聞く。サーバーが統合を答えられるのは、統合から30日まで。

サインインのあるアプリは、起動した時に誰もサインインしていなければ `stack.forgetPerson()` を呼ぶ。リクエストに人か `none` が付いていると、サーバーを読むだけでは端末の購入が答えに入らない事がある。そこで、答えが15分より古くなったら、読むだけでなく購入をもう一度送る。この送信には `AppGrowStack-Purchase-Refresh: 1` を付ける。サーバーは送った購入で答え、購入を今の人から動かさない。まだ人の決まっていない購入は、今の人の物になる。インストールとサインインの後の最初の送信・購読の更新・後から届いた購入も含めて、どの送信にも付ける。付けないのは、人がアプリの中で買った物と復元した物だけ。それが送れなかった時は、アプリを起動し直した後もヘッダーの無いリクエストで再送する。

後から届いた購入（保護者が後で承認した物や、アプリが閉じた後に終わった物など）は、人が頼んだ送信には数えない。その購読がもう別の人の物なら、今の人が復元するまで動かない。

サインインしていない間の購入は端末に残し、次にサインインした人の購入として送る。送るのは、今のApple Accountの物と言える時だけ。

- ストアが今返す購入は送る
- ストアが返さなくなった購読は送らない。期限の後に端末からも消す
- 消費型で売るパスは、ストアが返さない。SDKは、パスを買った時のApple Accountの `appTransactionID` を端末に残す。そのApple Accountを使っている間だけパスを送る。次の人に送る時も、サインアウト中も同じ。IDを読めない時は、端末に残した有効な購入がほかにあり、それをストアが返さない時だけ送らない。この時もパスは端末に残し、その購入の期限が過ぎたら送る。プランを変えただけの購読は、返さない物と数えない。アプリを入れ直さずにApple Accountを替えた時、`appTransactionID` がすぐ替わるかは、実機では未確認

アプリのセッションを先に切り替える。そうすると `app` が新しい人の答えを返す。`EntitlementResolver` を自分で作る時は `personChanged()` を呼ぶ。

自分で作る`EntitlementServer`に要るのは`read()`と`send(_:person:refreshing:)`だけ。`send(_:person:refreshing:)`は`EntitlementSending`を返す。中身は、答え・届かなかった取引（`unsent`）・サーバーが後でと答えた取引と理由（`postponed`）・断られた取引（`rejected`）。アプリにサインインがあるなら`person`も渡す（サインインしていなければ`nil`）。`send(_:person:refreshing:)`には、その取引を買った人が渡る。最初の引数には、人がアプリの中で買った物と復元した物が渡る。別の人から移すのはこれだけにする。`refreshing`には残りの取引が渡る。まだ人の決まっていない物だけをその人の物にし、ほかは移さずに答える。サーバーが人を統合するなら`mergedPeople(from:)`も渡し、渡されたIDのうち今の人に統合された物を返す。`read()`の答えに端末の購入が入らない時は、`readsPurchases`で`false`を返す。ほかの所でも権利を読むなら`latest`と`changes()`を渡すと、読み直さずにその答えを使う。

## テスト

```swift
let purchasing = FakePurchasing(offerings: [offering], purchaseOutcome: nil)
let server = FakeEntitlementServer(answer: nil)
let entitlements = EntitlementResolver(purchasing: purchasing, server: server, catalog: { catalog })
```

`FakePurchasing` は `purchases` と `restores` を記録し、`purchaseOutcome` を決めなければ買えた取引を返し、`emit(_:)` で取引を流す。答えの無い `FakeEntitlementServer` は、届かないサーバーと同じに動く。

`StorePurchasingConformance` は、どの `StorePurchasing` も同じように確認する。見るのは、商品の順番・持っている取引のIDと署名と購入の時刻・復元・購入の結果ごとの答え・パス・一覧に無い商品・更新・取引を終える順番・保留と期限切れと返金・支払いの猶予とその終わり・2回の購入・Google Playのプランの変更。渡される `StoreScript` から自分の実装を作り、画面を出した事・請求した事・終えた事・置き換えた事を `script.record` に書くと、守れていない決まりの名前を返す。

```swift
let conformance = StorePurchasingConformance(store: .appStore) { script in MyPurchasing(script) }
#expect(await conformance.violations() == [])
```
