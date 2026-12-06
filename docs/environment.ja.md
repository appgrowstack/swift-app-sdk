# ビルドの環境

`AppEnvironment` は、このビルドがストアのビルド（`production`）か試すためのビルド（`sandbox`）かと、その理由を1か所で決めます。どのコネクタもこれを送るので、サーバーはストアのビルドだけを数え、頼まれたときだけ試すビルドも出せます。

| 理由 | 値 | `channel` |
|---|---|---|
| `app_store` | `production` | `appstore` |
| `testflight` | `sandbox` | `testflight` |
| `xcode`・`simulator`・`debug_build`・`development_signed` | `sandbox` | `debug` |

決める順番: DEBUGのビルドは `debug_build`、シミュレーターは `simulator`。それ以外は `AppTransaction.shared` の確認した環境で決めます（`Production` → `app_store`、`Xcode` → `xcode`、`Sandbox` は `embedded.mobileprovision` があれば `development_signed`、無ければ `testflight`）。

## 使い方

```swift
import AppEnvironment
import AppGrowStackCore

let stack = AppGrowStack(publicKey: "pk_…", server: .production, installID: installID, app: .current())

Task { await AppEnvironment.refresh() }
```

- `AppEnvironment.current` はすぐ答えます。前の `refresh()` が確認して保存した値を使い、まだ無いときはレシートの名前（`sandboxReceipt`）と `embedded.mobileprovision` で決めます。
- `AppEnvironment.refresh()` は `AppTransaction.shared` を確認し、次の起動のために保存します。
- `AppEnvironment.resolve(isDebugBuild:isSimulator:hasEmbeddedProvisioningProfile:storeEnvironment:receiptName:)` は決まりだけの関数で、テストに使います。

## 送る物

- どのリクエストにもヘッダー `AppGrowStack-Environment: <値>/<理由>`（`sandbox/simulator`）。
- 計測の封筒とセッションの端末に `environment` と `environment_reason`。
- 封筒・セッション・問い合わせ・キャンペーン・設定の `channel` は `environment.channel` から決まります。アプリはchannelを渡しません。

## キャンペーンを試しに出す

`sandbox` のビルドだけ、回数の上限・対象の条件・holdout・製品全体のholdout・優先度を飛ばしてキャンペーンを出せます。

```sh
xcrun simctl launch booted com.example.app -AppGrowStackPreview paywall-locked-feature
xcrun simctl launch booted com.example.app -AppGrowStackPreview paywall-locked-feature=paywall_dark_v2,home-reward-card
```

起動の引数は `useRemoteScreens` が読みます。`=画面` で、セットの中の別の画面に差し替えます。セットに無いキャンペーンと画面は出しません。コネクタを使わないときは `CampaignEngine.preview = CampaignPreview.parse("…")`。試しに出したときは `campaign_eligible` を記録しません。
