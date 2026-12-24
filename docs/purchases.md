# Purchases and entitlements

The SDK buys, restores and answers "is this person Premium" in one place. The app picks one store implementation, builds the catalog from its manifest, and reads `Entitlement` from `EntitlementResolver`.

[Japanese](purchases.ja.md)

## Products

| Product | What it has | Depends on |
|---|---|---|
| `PurchasesCore` | `StorePurchasing`, `Purchasing`, the purchase types, `PurchaseCatalog`, `Entitlement`, `EntitlementRules`, `EntitlementResolver` | nothing |
| `PurchasesStoreKit` | `StoreKitPurchasing` and `Purchasing.storeKit` (StoreKit 2, the default) | `PurchasesCore` |
| `PurchasesRevenueCat` | `RevenueCatPurchasing` and `Purchasing.revenueCat(apiKey:)` for apps that still buy through RevenueCat | `PurchasesCore`, RevenueCat |
| `PurchasesTesting` | `FakePurchasing`, `FakeEntitlementServer`, `FakeEntitlementOverriding` | `PurchasesCore` |
| `PurchasesAppGrowStack` | `stack.purchases(...)`, the server connection, the offer signer and the stored cache | `AppGrowStackCore` |

Use one implementation per app. Only `PurchasesRevenueCat` depends on RevenueCat.

## The catalog

The catalog is the `paywall` object of the app manifest. Each offering lists its packages in the order the paywall shows them. A package names its App Store product (`ios`) and its Play product and base plan (`android`).

```swift
let catalog = try PurchaseCatalog(json: paywallJSON)
let offering = try await purchasing.offering("annual_offer")
```

`offering(_:)` throws `PurchaseFailure.productNotFound` when the offering is not in the catalog or the store has none of its products. `RevenueCatPurchasing` reads only the named RevenueCat offering and never falls back to the current one. Each `PurchasePackage` carries its offering, the plan, the store price, the introductory offer and whether this person can use it (`introEligible`).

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

`StoreKitPurchasing` puts the install id in `appAccountToken`, treats only verified transactions as purchased (`failed(.verification)` otherwise) and finishes a transaction right after it is verified. `PurchaseOption.promotional` asks the server for the offer signature; `winBack` uses a win-back offer on iOS 18 and later. Restore calls `AppStore.sync()`, so call it only from a button.

## The entitlement

```swift
let answer = await entitlements.ready(timeout: .milliseconds(1500))
if answer?.isPremium == true { openInsights() }

for await next in entitlements.updates { render(next) }
```

`Entitlement` has `isPremium`, `state` (`active`, `grace`, `billingRetry`, `expired`, `revoked`, `none`), `productID`, `plan`, `expiresAt`, `willRenew`, `source` and `checkedAt`. `source` is `store` (a purchase the server knows), `grant` (an app grant or a remote grant, with `grant`), `override` (the debug override) or `local` (the server could not be reached and the store decided).

The resolver answers in this order:

1. An override from `EntitlementOverriding`, when one is readable.
2. The server answer kept from the last 15 minutes (15 minutes exactly still counts).
3. Otherwise the server is read and the answer is kept. `AppGrowStackEntitlementServer` reads `stack.me`, one request for the person's segments, price tier, entitlement and offer windows, so an answer another part of the app just read is used.
4. When the server cannot be reached, the kept answer until it expires.
5. In every case, a Premium answer from the store alone (`Transaction.currentEntitlements`) makes the answer Premium.

It reads again on start, when the app returns to the foreground with an answer older than 15 minutes, after a purchase or restore, and when a transaction arrives. Transactions that could not be sent wait on the device (up to 50, oldest dropped) and are sent on the next start or foreground. `updates` and the `entitlement_changed` event come only when the answer changes. Before the first answer, `current` is not Premium, `state` is `none`, `source` is `local` and `checkedAt` is `nil`. `ready(timeout:)` waits for the first answer and returns `nil` after the timeout. `forget()` drops the kept answer and the unsent transactions.

An `EntitlementServer` of your own needs only `read()` and `send(_:)`. Give `latest` and `changes()` when something else also reads the entitlement, and the resolver uses that answer without asking again.

## Testing

```swift
let purchasing = FakePurchasing(offerings: [offering], purchaseOutcome: nil)
let server = FakeEntitlementServer(answer: nil)
let entitlements = EntitlementResolver(purchasing: purchasing, server: server, catalog: { catalog })
```

`FakePurchasing` records `purchases` and `restores`, returns a purchased transaction unless `purchaseOutcome` is set, and pushes transactions with `emit(_:)`. A `FakeEntitlementServer` without an answer behaves like an unreachable server.
