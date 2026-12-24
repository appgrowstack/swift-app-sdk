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
import ConfigAppGrowStack
import RulesCore

let stack = AppGrowStack(publicKey: "pk_…", signingKeys: [SigningKey(id: "k1", base64: "…")!], server: .production,
                         installID: installID, assignment: { await .resolve(installID: installID) }, app: .current())

Task { await AppEnvironment.refresh() }
```

- `AppEnvironment.current` はすぐ答えます。前の `refresh()` が確認して保存した値を使い、まだ無いときはレシートの名前（`sandboxReceipt`）と `embedded.mobileprovision` で決めます。
- `AppEnvironment.refresh()` は `AppTransaction.shared` を確認し、次の起動のために保存します。
- `AppEnvironment.resolve(isDebugBuild:isSimulator:hasEmbeddedProvisioningProfile:storeEnvironment:receiptName:)` は決まりだけの関数で、テストに使います。

## 送る物

- どのリクエストにもヘッダー `AppGrowStack-Environment: <値>/<理由>`（`sandbox/simulator`）。
- 計測の封筒とセッションの端末に `environment` と `environment_reason`。
- 封筒・セッション・問い合わせ・キャンペーン・設定の `channel` は `environment.channel` から決まります。アプリはchannelを渡しません。

## キャンペーンと案を試しに出す

`sandbox` のビルドだけ、試しのリンクで、回数の上限・対象の条件・holdout・製品全体のholdout・優先度を飛ばしてキャンペーンを出し、この端末を実験の案に入れられます。リンクはappgrowstackのconsoleと `app-growth` のCLIがQRで出します。

```text
https://example.com/app/preview/paywall-locked-feature=paywall_dark_v2,home-reward-card,experiment=paywall-copy:bold
```

項目は `,` でつなぎます。`<キャンペーン>` でキャンペーンを出し、`<キャンペーン>=<画面>` でセットの中の別の画面に差し替え、`experiment=<実験>:<案>` で端末をその案に入れます（規則・バケット・期間・製品全体のholdoutは飛ばします）。読めない項目は捨てます。Universal Linksで受けたURLを渡します。

```swift
.onOpenURL { url in
    if stack.handlePreview(url: url) { return }
}
```

`handlePreview(url:)` は、`production` のビルドとほかのリンクでは何も変えずに `false` を返します。キャンペーンは `stack.campaignRuntime` が、案は `stack.usePreview(config)`（`ConfigAppGrowStack`）が `RemoteConfigValues` に入れます。セットに無いキャンペーン・画面・案は出しません。コネクタを使わないときは `CampaignEngine.preview` と `RemoteConfigValues.preview`（`ConfigPreview`）を自分で入れます。試しに出したときは `campaign_eligible` を記録しません。入れた案も `experiment_exposed` を送りますが、`sandbox` のビルドなので数に入りません。
