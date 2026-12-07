# AppGrowStackのコネクタ

SDKの機能をAppGrowStackのサーバーにつなぐ。使う機能のコネクタだけを足す。

[English](appgrowstack.md)

SDKの機能はどれも単体で動きます。コネクタはAppGrowStackのサーバーとやり取りする所だけを足します。値の `AppGrowStack` が1つと、機能ごとのコネクタのproductです。

## 機能

- **つなぐ値は1つ。** `AppGrowStack` に公開キー・環境・install idを1回渡すと、どのコネクタもそこから読みます。機能にキーやURLを渡しません
- **コネクタは機能ごとに1つ。** 使う機能のproductに加えて、その機能のコネクタのproductを足します
- **共通の情報。** install idの小文字への揃えは1か所で行います。初回の日付は知っている中で一番早い物にします（指定しなければ `UserDefaults` に保存）。直近の出来事と出したキャンペーンは、問い合わせのコネクタのために `stack.activity` に持ちます
- **環境。** `.production`・`.staging`・`.local(URL)`。どのリクエストにも公開キーと `AppGrowStack-Client` のヘッダーを付けます
- **本人の端末。**どのリクエストにも`AppGrowStack-Device`（`stack.deviceHash`）と`AppGrowStack-Install`（install id）のヘッダーも付けます。appgrowstackはこれで本人の端末を数から外し、利用者だけを数えます。端末のidは最初に1回作る乱数で、キーチェーンに置きます（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`・iCloudに同期しない）。アプリを消して入れ直しても、アカウントを作り直しても変わりません。送るのは`sha256(公開キー+ ":" +端末のid)`だけで、端末のidそのものは端末の外に出ません。本人は、appgrowstackのconsoleの本人のリンク（`https://<製品のドメイン>/app/owner-claim/<token>`）をその端末で開き、端末に1回だけマークを付けます。アプリはユニバーサルリンクで受けたURLを`stack.claimOwner(url)`に渡します。tokenを1回送り、サーバーが受けたら`true`を返します。本人のリンクとアプリのリンクの見分けは`AppGrowStack.ownerClaimToken(in:)`でします。キーチェーンが使えないときは`UserDefaults`に置きます（そのときは入れ直すと変わります）。テストは`deviceStore: MemoryAppGrowStackDeviceStore()`を渡します
- **答えの読み方は1つの表。** `AppGrowStackAnswer` がどのコネクタでも同じに読みます。2xxは終わり、401・403・408・429・5xxは後で再送し、ほかの4xxは捨てます

- **群れ。** `stack.refreshSegments()` は、保存してある所属が1時間より古ければ、その人の群れを読み（`GET /v1/people/me/segments`）、`UserDefaults` に保存します。失敗したら保存してある所属を残します。設定とキャンペーンが読むのは `stack.segments` です。同じ答えにある値段の段階は `stack.priceTier` で、値段の実験は `stack.priceExperiment` で読めます。値段の段階を出したペイウォールを開くと、`ScreensAppGrowStack`が`stack.exposePriceTier()`を呼び、`experiment_exposed`（`key: pricing.tier`・`surface: price`）を起動ごとに1回記録します。要求には公開キーと `AppGrowStack-Install` を付けます。`assignment:` を渡すと `AppGrowStack-Assignment: <source>:<id>` を、`storefront:`（2文字かApp Storeの3文字）を渡すと2文字にして `AppGrowStack-Storefront` を付けます
- **差し込み口。** `stack.register(placement:source:facts:tappedAt:factsMs:completion:)` はリモート画面を出してよい所を示し、`purchased`・`closed`・`skipped` で答えます。`ScreensAppGrowStack` が無ければいつも `skipped` なので、アプリは自分の画面を出します。`source` はペイウォールを開いたきっかけ（カタログの `PaywallSource`。`limit`・`settings` など）で、`paywall_*` の記録に全部入ります。渡さない時はプレースメントの名前を使います。1つのプレースメントを複数のきっかけで使えます。`tappedAt` は利用者がタップした時に取った `ContinuousClock.now`、`factsMs` はアプリがfactsを読むのにかかったミリ秒で、どちらも `campaign_presented` に入ります。`tappedAt` が無ければ `register` から数えます

### コネクタ

| プロダクト | 機能 | 足す物 |
|---|---|---|
| `AppGrowStackCore` | なし | `AppGrowStack`・`AppGrowStackApp`・`AppGrowStackServer`・`stack.segments`・`stack.priceTier`・`stack.priceExperiment`・`stack.refreshSegments(force:)`・`stack.register(placement:source:facts:completion:)`・`stack.configContext`・`stack.startConfig(…)`（設定を作って`RemoteConfigValues.current`に置く）・`stack.exposePriceTier()` |
| `LinksAppGrowStack` | リンク | `stack.attributionResolver()`: インストールの流入元をサーバーで決める（`POST /v1/links/attributions`） |
| `NoticesAppGrowStack` | お知らせ | `stack.noticeSource()`: このインストールの言語・OS・アプリのバージョンに合うお知らせを取り（`GET /v1/notices`）、既読にする（`POST /v1/notices/read`） |
| `SupportAppGrowStack` | 問い合わせ | `stack.supportTransport(uid:tokens:)`: スクリーンショット付きの問い合わせ・そのインストールの問い合わせと返事（オーナーのトークンはKeychain）・ヘルプの記事をサーバーで扱う。`stack.supportContext(isPremium:sessionID:)`: 直近の出来事と出したキャンペーンを含む情報 |
| `CampaignAppGrowStack` | キャンペーン | `stack.campaignSource(fallback:)`: 組をサーバーから取る（ETag・304）。最初の取得が通るまでは同梱した組を使う。`CampaignParams.config()`: キャンペーンの`{ "param": … }`を`RemoteConfigValues.current`から読む |
| `NotificationsAppGrowStack` | 通知 | `stack.notificationOpenReporter()`: 通知が開かれたことをサーバーに伝える（`POST /v1/notify/opened`）。`report(sendID:)` を `NotificationCenterDelegate(reportOpened:)` に渡す |
| `SessionsAppGrowStack` | 行動の記録 | `stack.sessionSink()`: 軽い記録のバッチを送る `SessionSink`（`POST /v1/sessions/batches`）。サーバーが決めた録画の要否・残すプロパティ・録画を送るためのトークン・ライブの依頼を返す。`stack.sessionReplaySink()`: 録画の塊を送る（`PUT /v1/sessions/:session_id/segments/:seq`）。`stack.sessionDiagnosticSink()`: MetricKitの診断を呼び出しのツリーごと送る。`SessionDiagnosticOutbox(sink:)` に渡す（`POST /v1/sessions/diagnostics`）。`stack.sessionLiveConnector()`: ライブのWebSocket。`AppGrowStack.sessionEventProps(sessions)`: 計測の出来事に付ける `session_id` と `screen`（`AnalyticsBatchSink(extraProps:)` に渡す）。サーバーが出来事とセッションをつなぐ |
| `ConfigAppGrowStack` | リモートの設定 | `stack.configSource(fallback:)`・`stack.configAssignment()`: 設定の組をサーバーから取る（ETag・304）。最初の取得が通るまでは同梱した組を使う |
| `ScreensAppGrowStack` | リモートの画面 | `stack.useRemoteScreens(campaigns:host:assignment:)`: `register` に型 `screen` のキャンペーンが選んだ画面で答え、`RemoteScreenHost` で開く。売るOfferingはその人の値段の段階の物（EU・英国と `install_id` では既定の段階）。`stack.screenBundles()`: sha256でバンドルを取る（`GET /v1/screens/bundles/:public_key/:sha256`） |

## はじめに

```swift
import AppGrowStackCore
import AppLinks
import LinksAppGrowStack

let stack = AppGrowStack(
    publicKey: "pk_…",
    server: .production,
    installID: installID,                 // the id your analytics uses for this install
    app: .current()
)

@MainActor let attribution = AttributionReporter(
    installID: stack.installID,
    appVersion: stack.app.version,
    resolver: stack.attributionResolver(),
    firstOpenAt: stack.firstSeenAt
)
```

### ほかのコネクタ

```swift
import SupportAppGrowStack
import SupportCore

@MainActor let support = SupportCenter(
    transport: stack.supportTransport(uid: { auth.uid }),
    lang: stack.app.lang,
    context: stack.supportContext(isPremium: { premium.isPremium })
)
```

```swift
import CampaignAppGrowStack
import CampaignCore

let campaigns = CampaignEngine(
    fetcher: stack.campaignSource(fallback: BundledCampaignSetFetcher(resource: "campaigns")),
    context: campaignContext,
    person: stack.person,
    isInternalDevice: stack.isInternalDevice,
    segments: { stack.segments },          // the saved segments, for { "segment": … } in audiences
    params: .config(),                     // { "param": … } values read from RemoteConfigValues.current
    placements: [CampaignTemplate.TrialOffer.self],
    record: { event in analytics.track(event.name, event.parameters) }
)
```

```swift
import ConfigAppGrowStack
import ConfigCore

let config = stack.startConfig(                  // also installs RemoteConfigValues.current
    source: stack.configSource(fallback: BundledConfigSetSource(resource: "config")),
    bundled: .bundled("config"),
    assignment: await stack.configAssignment(),   // appTransactionID, else the install id
    record: { event in analytics.track(event.name, event.parameters) }
)

Task { await stack.refreshSegments(assignment: AppGrowStackAssignment(source: "app_transaction", id: transactionID), storefront: "JPN") }
```

```swift
import ScreensAppGrowStack
import ScreensWebKit

@MainActor let host = stack.remoteScreenHost(purchasing: purchases,
                                             record: { event in analytics.track(event.name, event.props) })
let assignment = await stack.configAssignment()
@MainActor let screens = stack.useRemoteScreens(campaigns: campaigns, host: host,
                                                assignment: AppGrowStackAssignment(source: assignment.source.rawValue, id: assignment.id))
Task { await screens.refresh() }

let tappedAt = ContinuousClock.now
stack.register(placement: "locked_feature", source: "limit", facts: ["habit_name": .string(habit.name)], tappedAt: tappedAt,
               factsMs: factsMs) { result in
    if result == .skipped { showBuiltInPaywall() }
}
```

開くボタンが見えている間、画面を持つ。キャンペーンは下見だけで、`register` で出すまで何も記録せず数えない。閉じた後も持ち続けるので、次のタップではすぐに出る。

```swift
await screens.visible("locked_feature", source: "limit", facts: ["habit_name": .string(habit.name)])
```

## API

主な型。

| 型 | 役割 |
|---|---|
| `AppGrowStack` | どのコネクタも読む1つの値。公開キー・環境・install id・アプリ・端末のハッシュ・群れ・値段の段階・`activity`・`register(placement:source:facts:tappedAt:factsMs:completion:)` |
| `AppGrowStackServer`・`AppGrowStackApp` | どのサーバーとやり取りするかと、コネクタが伝えるビルド |
| `AppGrowStackStorage`・`AppGrowStackDeviceStore`・`AppGrowStackSegmentStore` | 起動をまたいで持つ物。`Memory…`はテストとプレビュー用 |
| `AppGrowStackHTTP` | コネクタの要求を送る（既定は`URLSessionAppGrowStackHTTP`）。テストではフェイクを渡す |
| `AppGrowStackAnswer` | どのコネクタも答えの状態をこの表で読む |
| `AppGrowStackAssignment`・`AppGrowStackStorefront` | 案を割り当てるidと、群れの要求に付けるストアの国 |
| `AppGrowStackPriceExperiment` | その人の値段の実験（`experiment`・`variant`・`layer`・`propensity`） |
| `AppGrowStackPlacementResult`・`AppGrowStackFact`・`AppGrowStackTap` | `register`の答え・差し込み口がリモート画面に渡す値・差し込み口の処理が受け取るタップからの時間 |
| コネクタの型 | `AppGrowStackCampaignSetFetcher`・`AppGrowStackConfigSetSource`・`AppGrowStackAttributionResolver`・`AppGrowStackNotificationOpenReporter`・`AppGrowStackSessionSink`・`AppGrowStackReplaySink`・`AppGrowStackLiveConnector`・`AppGrowStackSupportTransport`・`AppGrowStackRemoteScreens`。上の表の`stack.…`で作る |
