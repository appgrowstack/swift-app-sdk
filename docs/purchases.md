# Purchases and entitlements

The SDK buys, restores and answers "is this person Premium" in one place. The app picks one store implementation, builds the catalog from its manifest, and reads `Entitlement` from `EntitlementResolver`.

[Japanese](purchases.ja.md)

## Products

| Product | What it has | Depends on |
|---|---|---|
| `PurchasesCore` | `StorePurchasing`, `Purchasing`, the purchase types, `PurchaseCatalog`, `Entitlement`, `EntitlementRules`, `EntitlementResolver`, `AppEntitlementReading` | nothing |
| `PurchasesStoreKit` | `StoreKitPurchasing` and `Purchasing.storeKit` (StoreKit 2, the default) | `PurchasesCore` |
| `PurchasesRevenueCat` | `RevenueCatPurchasing` and `Purchasing.revenueCat(apiKey:)` for apps that still buy through RevenueCat | `PurchasesCore`, RevenueCat |
| `PurchasesTesting` | `FakePurchasing`, `FakeEntitlementServer`, `FakeEntitlementOverriding`, `FakeAppEntitlement`, `StorePurchasingConformance` | `PurchasesCore` |
| `PurchasesAppGrowStack` | `stack.purchases(...)`, the server connection, the offer signer and the stored cache | `AppGrowStackCore` |

Use one implementation per app. Only `PurchasesRevenueCat` depends on RevenueCat.

## The catalog

The catalog is the `paywall` object of the app manifest. Each offering lists its packages in the order the paywall shows them. A package names its App Store product (`ios`) and its Play product and base plan (`android`).

```swift
let catalog = try PurchaseCatalog(json: paywallJSON)
let offering = try await purchasing.offering("annual_offer")
```

`offering(_:)` throws `PurchaseFailure.productNotFound` when the offering is not in the catalog or the store has none of its products. `RevenueCatPurchasing` reads only the named RevenueCat offering and never falls back to the current one. Each `PurchasePackage` carries its offering, the plan, the store price, the name in the store (`displayName`), the introductory offer and whether this person can use it (`introEligible`).

`StoreKitPurchasing` waits for the first answer of the App Store about `introEligible`, which can take seconds. StoreKit gives only yes or no and never says that it could not find out, so a no is asked again each time you read the offering. That waits for 1 second at most, then gives the no it had. A yes that arrives later is used the next time you read. A yes is kept until a purchase, a restore or a new transaction. After that it counts as a no and is asked again in the same way. Read the offering again when you are about to show the offer. Do not keep `introEligible` in your app.

### Passes

A pass is bought once and ends after a length. The stores do not say when it ends, so write `pass_length` on each pass in the `paywall` of the manifest:

```json
{ "id": "pass_30d", "plan": "pass", "ios": "app_pass_30d", "android": { "product": "app_pass_30d" }, "pass_length": { "unit": "day", "count": 30 } }
```

The pass ends that long after its purchase time. A pass bought while another one runs starts when that one ends, so its days are added. A refunded pass takes its days back. Passes of every product count together, as on the server. Without a length, a pass is not Premium: the SDK never treats it as Premium without an end. `PurchasePackage.passLength` carries the length to the screen.

In a debug build, `Purchasing.storeKit` stops the app when the catalog sells a pass without a length, and `Purchasing.revenueCat` when it sells any pass on iOS, because RevenueCat does not say when a pass ends. The message names the products. A release build is not stopped.

### Consumables

A product that a person buys again and again, for example a seat, has the plan `consumable`:

```json
{ "id": "seat", "plan": "consumable", "ios": "app_seat", "android": { "product": "app_seat" } }
```

It never makes a person Premium, and paywalls do not show it. Sell it from a screen of your own with `offering(_:)` and `purchase(_:)` of `EntitlementResolver`. The resolver calls `finish(_:)` only after the server accepted the purchase. One that could not be sent stays on the device and is sent on the next start or foreground, and before the same product is bought again. A purchase that the server refuses stays unfinished and is sent again by the next version of your app, except one that the store took back (`purchase_gone`) or a test purchase that your server does not take (`test_store`): those are finished.

While a purchase of a product is unfinished, `purchase` answers `.failed(.alreadyOwned)` for the same product, because the App Store would hand over the same purchase again without charging. This is also so when the purchase belongs to another person who used this device: it is sent only for that person. Tell the person that the purchase before is still being processed. After `forget()`, the purchases that are left are sent for the person of that moment.

Your server counts the purchases with the RPC `purchases`, one item for each purchase. `originalID` of the bought `StoreTransaction` is `original_transaction_id` there. `purchase` returns after the purchase was sent or could not be sent, so ask your server after it, and again later when the item is not there yet. Use `StoreKitPurchasing`: with `RevenueCatPurchasing`, RevenueCat finishes the purchase by itself.

### A year paid by month

When the annual product has a monthly plan with a 12-month commitment in App Store Connect, the annual package has `commitment`: the price of one payment, the number of payments and the total. Buy it with the package named by `commitment.packageID` (`12mo_commitment`).

```swift
if let commitment = offering.package("$rc_annual")?.commitment, let monthly = offering.package(commitment.packageID) {
    show(monthly.price, times: commitment.installments, total: commitment.totalPrice)
    let outcome = await entitlements.purchase(monthly, option: nil)
}
```

`PurchasesStoreKit` reads and sells it on iOS 26.4 and later. On older versions `commitment` is `nil`, and buying the commitment package gives `failed(.notAllowed)`: it is never sold as the plain annual or monthly plan. It cannot be combined with a `PurchaseOption`.

## Buying and restoring

```swift
let purchases = stack.purchases(.storeKit, catalog: { catalog })
let entitlements = purchases.entitlements
entitlements.start()

let outcome = await entitlements.purchase(offering.packages[0], option: nil)
let restored = await entitlements.restore()
```

| Result | Cases |
|---|---|
| `PurchaseOutcome` | `purchased(StoreTransaction)`, `cancelled`, `pending`, `failed(PurchaseFailure)` |
| `RestoreOutcome` | `restored([StoreTransaction])`, `nothingToRestore`, `failed(PurchaseFailure)` |
| `PurchaseFailure` | `storeUnavailable`, `productNotFound`, `notAllowed`, `network`, `verification`, `alreadyOwned`, `store(code:)` |

`StoreKitPurchasing` puts the install id in `appAccountToken`, and treats only verified transactions as purchased (`failed(.verification)` otherwise). `EntitlementResolver` saves a transaction on the device, finishes it, and then sends it. A consumable is finished after the server accepted it. If you buy without the resolver, call `finish(_:)` after you have given what was bought. A second purchase during a purchase opens no screen and gives `cancelled`. `PurchaseOption.promotional` asks the server for the offer signature; `winBack` uses a win-back offer on iOS 18 and later. Restore calls `AppStore.sync()`, so call it only from a button.

Restoring sends every transaction of the Apple Account, products that left the catalog too, and gives `restored` when the answer is Premium. When something could not be sent, it gives `failed(.network)`.

## The entitlement

```swift
let answer = await entitlements.ready(timeout: .milliseconds(1500))
if answer?.isPremium == true { openInsights() }

for await next in entitlements.updates { render(next) }
```

`Entitlement` has `isPremium`, `state` (`active`, `grace`, `billingRetry`, `expired`, `revoked`, `none`), `productID`, `plan`, `expiresAt`, `willRenew`, `source` and `checkedAt`. `source` is `store` (a purchase the server knows), `grant` (an app grant or a remote grant, with `grant`), `override` (the debug override) or `local` (the server could not be reached and the store decided).

The resolver answers in this order:

1. An override from `EntitlementOverriding`, when one is readable.
2. The server answer kept from the last 15 minutes (15 minutes exactly still counts), unless it has ended or was read later than the device clock says.
3. Otherwise the server is read and the answer is kept. `AppGrowStackEntitlementServer` reads `stack.me`, one request for the person's segments, price tier, entitlement and offer windows, so an answer another part of the app just read is used.
4. When the server cannot be reached, the kept answer until it expires, and a subscription for `grace` after that.
5. In every case, a Premium answer from the store alone (`Transaction.currentEntitlements`) makes the answer Premium.

It reads again on start, when the app returns to the foreground with an answer older than 15 minutes, after a purchase or restore, and when a transaction arrives. Transactions that could not be sent wait on the device and are sent on the next start, foreground or refresh. The server answers for each one. A refused one is recorded as `purchase_rejected` with its reason and is not sent again until the person restores. It is also sent once more after the version of the app or the SDK changes, for the person who bought it, unless the reason is `purchase_gone` or `test_store`. This does not change when another person signs in, and the same purchase is recorded once. One that the server put off, for example because the payment is not finished, stays and is sent once each time the app opens. It does not make a restore fail, unless the server could not reach the store. Transactions are sent 20 at a time. When one request fails, its transactions stay and the others are still sent. Without a connection, all of them stay. `updates` and the `entitlement_changed` event come only when the answer changes. When the store says Premium, or a kept answer of the server or the app says so and has not ended, that is the first answer, and the server's answer corrects it. When the kept answer is a refund, the server is asked first. A person who was not Premium and buys is Premium before the purchase is sent, and after `start()` `purchase` returns at that moment. `refresh()` waits until the purchase was sent. When a request was already running before the purchase, `purchase` waits for that one. Before the first answer, `current` is not Premium, `state` is `none`, `source` is `local` and `checkedAt` is `nil`. `ready(timeout:)` waits for the first answer and returns `nil` after the timeout. `forget()` drops the kept answer and the unsent transactions, and returns `current` and `updates` to the answer before the first one. `ready(timeout:)` waits again, so call `foreground()` for the next answer. It does this at once, also while a request is running, and the answer of that request is dropped. When another person signs in, the Premium of the person before ends before the server is asked, unless the store of the device says Premium.

After `start()`, it also reads the store and the server again when the answer ends, and at the end of a grace, while the app stays open. The person stays Premium until the new answer is there. When the renewal of a subscription is not there yet, `foreground()`, `refresh()` and a transaction keep Premium too, until it reads a second time 30 seconds after the end and decides. When the subscription ended there and may still renew, it reads once more 15 minutes later. A refund, another person and the first answer after launch do not wait. When the answer stays past its end, it reads once every 15 minutes. `stop()` cancels the check.

### Grace and what the app knows

```swift
let purchases = stack.purchases(.storeKit, catalog: { catalog }, app: FamilyEntitlement(), grace: 7 * 86_400)

struct FamilyEntitlement: AppEntitlementReading {
    func appEntitlement() async -> AppEntitlement {
        guard let family = try? await api.family() else { return .unavailable }
        return family.isPremium ? .granted(reason: "family", until: family.until) : .none
    }
}
```

While the App Store retries a failed payment in its billing grace, the person stays Premium until `gracePeriodExpirationDate`, with `state` `grace`. The end from the server (`grace_until`) is used in the same way. A year paid by month has no billing grace.

`grace` adds to this. It keeps a subscription Premium for that long after `grace_until`, or after `expiresAt` when there is none, when nothing newer can be read, with `state` `grace`. It is 3 days unless you pass it, so a person without a connection on the day of the renewal stays Premium. An answer that the subscription ended or was revoked is believed at once. When the App Store tells the device that the purchase was refunded, `grace` ends at once, also without a connection. A purchase that only disappears from the store keeps `grace`, because a late renewal looks the same. A person who had the product twice, for example an own purchase and one from the family, keeps `grace` too. After a refund ends `grace`, the SDK reads again 30 seconds later and then every 15 minutes while `grace` would last, so a renewal that arrives late is found. A `StorePurchasing` of your own tells a refund with `latestTransaction(productID:)`. One that wraps another passes `latestTransaction(productID:)` and `accountID()` to it. A subscription that will not renew and a pass have no grace.

`app` adds an entitlement that only the app's server knows, such as one shared by a family. It is read only when neither the server nor the store says Premium, and the answer is kept for 15 minutes. `unavailable` keeps the last answer until its `until`. The result has `source` `grant` and `grant.kind` `app`.

### When the person changes

```swift
let session = try await signIn()
if let person = session.person { stack.adopt(person) }
await purchases.entitlements.foreground()
```

The purchases belong to the Apple Account, so the store has no sign-in, and nothing is checked before a purchase or a restore. When the person of the stack changes (`stack.adopt(_:)` or `stack.forgetPerson()`), the resolver drops the answers kept for the person before, sends the purchases of this Apple Account again and reads the new person's entitlement. The person of the stack goes with the request as `AppGrowStack-Person` (the adopted id, or `none` after `forgetPerson()`). A purchase that already has a person moves to another person only when that person restores or buys in the app. Opening the app, coming back to it and signing in never move it, so two people who share one Apple Account keep what they have. The person who signs in is Premium on this device, because the server answers for the purchases that were sent. Your own server and the other devices of that person see Premium only after the restore. The same holds after an app without a sign-in was installed again. A restore while nobody is signed in is not a restore of the person who signs in later. A started resolver does this by itself. Call `foreground()` when the next screen must wait for the answer. A purchase that could not be sent for a person waits until that person is back and is not sent for anyone else. It moves to another person only when the server says that the person was merged into them: `mergedFrom` of the identity given to `adopt(_:)` names the person, and for the others that still wait the resolver asks `POST /v1/people/me/merges` at launch and after an identity. The server knows a merge for 30 days.

When people sign in to your app, call `stack.forgetPerson()` at launch when nobody is signed in. While the request carries a person or `none`, a read may not see the purchases of the device. So when the answer is 15 minutes old, the resolver sends the purchases again instead of only reading. These carry `AppGrowStack-Purchase-Refresh: 1`: the server answers for them and leaves them with the person who has them. A purchase that has no person yet goes to the current person. Every send carries the header, also the first one after an installation or a sign-in, a renewal and a purchase that arrives by itself. Only what a person bought or restored in the app goes in a request without it. When that could not be sent, it is still sent without it later, also after the app was started again.

A purchase that arrives by itself, for example one that a parent approved later or one that finished after the app was closed, counts as a send of the app and not of a person. When its subscription already belongs to someone else, it stays there until the current person restores.

A purchase made while nobody was signed in is remembered and sent for the next person who signs in, when it still belongs to this Apple Account:

- One that the store returns now is sent.
- A subscription that the store no longer returns is not sent. After its end it is forgotten.
- A pass sold as a consumable is never returned by the store. The SDK keeps the `appTransactionID` of the Apple Account when the pass is bought, and sends the pass only while that account is in use, for the next person and also while signed out. When the id cannot be read, the pass is sent unless another remembered purchase that still runs is missing from the store. It then stays on the device and is sent once that purchase has ended. A changed plan does not count as missing. Not checked on a real device: whether `appTransactionID` changes at once when the Apple Account is changed without installing the app again.

Switch the app's session first, so that `app` answers for the new person. With an `EntitlementResolver` of your own, call `personChanged()`.

An `EntitlementServer` of your own needs only `read()` and `send(_:person:refreshing:)`. It returns `EntitlementSending`: the answer, the transactions that did not arrive (`unsent`), the ones the server put off with the reason (`postponed`) and the refused ones (`rejected`). When people sign in to your app, give `person` too (`nil` when nobody is signed in); `send(_:person:refreshing:)` gets the person the transactions belong to, with what a person bought or restored in the app first and all others in `refreshing`. Move a purchase to that person only for the first ones. Answer for the others, and give them to that person only when they have no person yet. Give `mergedPeople(from:)` when your server merges people: it returns those of the given ids that are now the current person. Return `false` from `readsPurchases` while `read()` does not see the purchases of the device. Give `latest` and `changes()` when something else also reads the entitlement, and the resolver uses that answer without asking again.

## Testing

```swift
let purchasing = FakePurchasing(offerings: [offering], purchaseOutcome: nil)
let server = FakeEntitlementServer(answer: nil)
let entitlements = EntitlementResolver(purchasing: purchasing, server: server, catalog: { catalog })
```

`FakePurchasing` records `purchases` and `restores`, returns a purchased transaction unless `purchaseOutcome` is set, and pushes transactions with `emit(_:)`. A `FakeEntitlementServer` without an answer behaves like an unreachable server.

`StorePurchasingConformance` checks any `StorePurchasing` in the same way: the catalog order, the owned transactions with their id, signed value and purchase time, restoring, each purchase result, passes, products outside the catalog, updates, finishing, waiting, ended and refunded purchases, the billing grace and its end, a purchase made twice, and a change of plan on Google Play. Build your implementation from the `StoreScript` it gives, and report what it opens, charges, finishes and replaces to `script.record`. It returns the names of the rules that were broken.

```swift
let conformance = StorePurchasingConformance(store: .appStore) { script in MyPurchasing(script) }
#expect(await conformance.violations() == [])
```
