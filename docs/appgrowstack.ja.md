# AppGrowStackのコネクタ

SDKの機能をAppGrowStackのサーバーにつなぐ。使う機能のコネクタだけを足す。

[English](appgrowstack.md)

SDKの機能はどれも単体で動きます。コネクタはAppGrowStackのサーバーとやり取りする所だけを足します。値の `AppGrowStack` が1つと、機能ごとのコネクタのproductです。

## 機能

- **つなぐ値は1つ。** `AppGrowStack` に公開キー・環境・install idを1回渡すと、どのコネクタもそこから読みます。機能にキーやURLを渡しません
- **コネクタは機能ごとに1つ。** 使う機能のproductに加えて、その機能のコネクタのproductを足します
- **よく使う配線は1つの初期化で。** `AppGrowStackSetup`（`SetupAppGrowStack`）が、`Info.plist` の公開キー（`APPGROWSTACK_PUBLIC_KEY`・`pk_` で始まらなければ使わない）から値を作り、行動の記録と録画、流入元の報告（sandboxのビルドでは作らない）を作ります。`tap` はアプリの出来事をキャンペーン・`stack.activity`・行動の記録に渡します。`campaignRecord(_:)` と `remoteScreenRecord(_:)` はSDKの出来事を `AnalyticsEvent` にし、出したキャンペーンを `stack.activity` に残します。`start()` は録画と流入元の報告を1回だけ始めます。`links(routes:track:)` は流入元の報告を共にする `AppLinks` を作ります。サーバーの答えの行き先はこれに渡り、`links.campaignFacts` がリンクの値をキャンペーンに渡します
- **署名の公開キーを渡すのは1か所。** `signingKeys:`に、組の署名を確認するEd25519の公開キーを渡します。キーを替える間だけ2つにします。キャンペーン・ペイウォール・設定・メディアのカタログは、どれもこのキーで確認します。公開キーはシークレットではありません。`.production`で空なら、開発中のビルドは止まり、リリースのビルドは`stack.remoteScreenHost`が`sdk_misconfigured(reason: signing_keys_missing)`を起動ごとに1回記録します。`[]`を渡してよいのは`.staging`と`.local`だけです
- **共通の情報。** install idの小文字への揃えは1か所で行います。初回の日付は知っている中で一番早い物にします（指定しなければ `UserDefaults` に保存）。直近の出来事と出したキャンペーンは、問い合わせのコネクタのために `stack.activity` に持ちます
- **環境。** `.production`・`.staging`・`.local(URL)`。どのリクエストにも公開キーと `AppGrowStack-Client` のヘッダーを付けます
- **本人の端末。**どのリクエストにも`AppGrowStack-Device`（`stack.deviceHash`）と`AppGrowStack-Install`（install id）のヘッダーも付けます。appgrowstackはこれで本人の端末を数から外し、利用者だけを数えます。端末のidは最初に1回作る乱数で、キーチェーンに置きます（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`・iCloudに同期しない）。アプリを消して入れ直しても、アカウントを作り直しても変わりません。送るのは`sha256(公開キー+ ":" +端末のid)`だけで、端末のidそのものは端末の外に出ません。本人は、appgrowstackのconsoleの本人のリンク（`https://<製品のドメイン>/app/owner-claim/<token>`）をその端末で開き、端末に1回だけマークを付けます。アプリはユニバーサルリンクで受けたURLを`stack.claimOwner(url)`に渡します。tokenを1回送り、サーバーが受けたら`true`を返します。本人のリンクとアプリのリンクの見分けは`AppGrowStack.ownerClaimToken(in:)`でします。キーチェーンが使えないときは`UserDefaults`に置きます（そのときは入れ直すと変わります）。テストは`deviceStore: MemoryAppGrowStackDeviceStore()`を渡します
- **答えの読み方は1つの表。** `AppGrowStackAnswer` がどのコネクタでも同じに読みます。2xxは終わり、401・403・408・429・5xxは後で再送し、ほかの4xxは捨てます

- **その人の値を1回で読む。** `stack.me.refresh()` は、グループ・値段の段階・権利・オファーの期間をまとめて読みます（`GET /v1/people/me`）。どれかを読んでから15分を過ぎたか、まだ読んでいないときだけ読みます。同時に呼ぶと、要求は1本にまとまります。サーバーが読めなかった値は、前の値と読んだ時刻を残し、次に呼んだ時に読み直します。`stack.me.saved` に4つの値と読んだ時刻があり、`UserDefaults` に保存します。設定とキャンペーンが読むのは `stack.segments` です。値段の段階は `stack.priceTier` で、値段の実験は `stack.priceExperiment` で読めます。権利は `stack.purchases(…)` に、オファーの期間は `stack.offerWindows()` に渡ります。購入と期間の開始の答えはすぐ反映し、その前に始まった読み取りの答えでは戻りません。その人の段階のペイウォールを開くと、キャンペーンの実行が`stack.exposePriceTier()`を呼び、`experiment_exposed`（`key: pricing.tier`・`surface: price`）を起動ごとに1回記録します
- **値段を決める相手。** サーバーは決めた段階を30日使うので、どの読み取りにも `AppGrowStack-Assignment: <source>:<id>` と `AppGrowStack-Storefront`（2文字）を付けます。`AppGrowStack` に1回だけ渡します。`assignment:` に既定はなく、`ConfigAppGrowStack` の `.resolve(installID:)` が設定と同じidを返します。`storefront:` の既定はApp Storeの国です。読み取りはこの2つがそろうのを待ちます
- **差し込み口。** 差し込み口は `stack.campaignRuntime(campaigns:host:)` が作る `CampaignRuntime` を通ります（[リモートの画面](screens.ja.md#campaign-runtime)）。コネクタはその人の値段の段階・割り当ての元・ストアの国・`stack.me.refresh` を渡し、`sandbox` のビルドでは試し出しのリンクのキャンペーンも渡します

### コネクタ

| プロダクト | 機能 | 足す物 |
|---|---|---|
| `AppGrowStackCore` | なし | `AppGrowStack`（`firstSeenAt` の既定は `AppGrowStack.installedAt()`＝アプリのLibraryのフォルダを作った日）・`AppGrowStack.publicKey(bundle:)`・`AppGrowStackApp`・`AppGrowStackServer`・`stack.segments`・`stack.priceTier`・`stack.priceExperiment`・`stack.me`・`stack.configContext`・`stack.startConfig(…)`（設定を作って`RemoteConfigValues.current`に置く）・`stack.exposePriceTier()` |
| `LinksAppGrowStack` | リンク | `stack.attributionResolver()`: インストールの流入元をサーバーで決める（`POST /v1/links/attributions`）。`stack.attributionReporter()`: install id・バージョン・`firstSeenAt` を渡した `AttributionReporter`。sandboxのビルドでは `nil` |
| `MediaAppGrowStack` | メディア | `stack.startMedia(...)`: カタログを読み（`GET /v1/media/catalogs/:key`。ETag・環境・答えの頭 `AppGrowStack-Country`）、公開の物はカタログの `base_url` から、有料の物は署名付きのURL（`POST /v1/media/private-urls`。ユーザーのトークンは頭 `AppGrowStack-User`）で取る `MediaLibrary`。署名が`stack.signingKeys`に合わないカタログは捨てる |
| `SetupAppGrowStack` | 計測・キャンペーン・リンク・行動の記録 | `AppGrowStackSetup`: 値・行動の記録・録画・流入元の報告を1つにまとめる。`AppGrowStackEventTap`・`CampaignAnalyticsEvent`・`RemoteScreenAnalyticsEvent`・`LinkAnalyticsEvent`。`tap` は `kind` が `app` か `deferred` の `link_opened` をキャンペーンに渡す |
| `NoticesAppGrowStack` | お知らせ | `stack.noticeSource()`: このインストールの言語・OS・アプリのバージョンに合うお知らせを取り（`GET /v1/notices`）、既読にする（`POST /v1/notices/read`） |
| `SupportAppGrowStack` | 問い合わせ | `stack.supportTransport(uid:tokens:)`: スクリーンショット付きの問い合わせ・そのインストールの問い合わせと返事（オーナーのトークンはKeychain）・ヘルプの記事をサーバーで扱う。`stack.supportContext(isPremium:sessionID:)`: 直近の出来事と出したキャンペーンを含む情報 |
| `CampaignAppGrowStack` | キャンペーン | `stack.campaignSource(fallback:)`: 組をサーバーから取る（ETag・304）。最初の取得が通るまでは同梱した組を使う。`stack.bundledCampaignSource()`: その同梱の組を、アプリの`appgrowstack-campaigns.json`から読む。署名を確認し、中の画面を画面の保存先に入れるので、圏外の最初の起動でも同じ画面が出る。フォルダの中のファイルは`AppGrowStack.bundledCampaigns(.main, subdirectory: "…")`を渡す。`CampaignParams.config()`: キャンペーンの`{ "param": … }`を`RemoteConfigValues.current`から読む。`stack.campaignRuntime(campaigns:host:facts:)`: その人の値段の段階のOfferingを売る`CampaignRuntime`（EU・英国と `install_id` では既定の段階）。`stack.campaignPricing`: その値段の部分だけ。`stack.remoteScreenHost(…)`・`stack.screenBundles()`: sha256でバンドルを取る（`GET /v1/screens/bundles/:public_key/:sha256`） |
| `NotificationsAppGrowStack` | 通知 | `stack.notificationOpenReporter()`: 通知が開かれたことをサーバーに伝える（`POST /v1/notify/opened`）。`report(sendID:)` を `NotificationCenterDelegate(reportOpened:)` に渡す |
| `SessionsAppGrowStack` | 行動の記録 | `stack.sessionSink()`: 軽い記録のバッチを送る `SessionSink`（`POST /v1/sessions/batches`）。サーバーが決めた録画の要否・残すプロパティ・録画を送るためのトークン・ライブの依頼を返す。`stack.sessionReplaySink()`: 録画の塊を送る（`PUT /v1/sessions/:session_id/segments/:seq`）。`stack.sessionDiagnosticSink()`: MetricKitの診断を呼び出しのツリーごと送る。`SessionDiagnosticOutbox(sink:)` に渡す（`POST /v1/sessions/diagnostics`）。`stack.sessionLiveConnector()`: ライブのWebSocket。`AppGrowStack.sessionEventProps(sessions)`: 計測の出来事に付ける `session_id` と `screen`（`AnalyticsBatchSink(extraProps:)` に渡す）。サーバーが出来事とセッションをつなぐ |
| `ConfigAppGrowStack` | リモートの設定 | `stack.configSource(fallback:)`・`stack.configAssignment()`: 設定の組をサーバーから取る（ETag・304）。最初の取得が通るまでは同梱した組を使う |

## はじめに

```swift
import AnalyticsCore
import AppLinks
import CampaignCore
import SetupAppGrowStack

@MainActor let setup = AppGrowStackSetup(
    installID: installID,                 // the id your analytics uses for this install
    uid: { auth.uid },
    noCaptureScreens: ["support"]
)
let stack = setup.stack                   // nil when Info.plist has no APPGROWSTACK_PUBLIC_KEY

let analytics = MultiplexAnalytics([sink, setup.tap])
let links = setup.links(                  // before start(), so the first answer can wait for the paste button
    routes: AppRoutes(webDomain: "example.com", file: try AppRoutesFile()),
    track: analytics.track
)
let campaigns = CampaignEngine(
    fetcher: fetcher,
    context: campaignContext,
    person: { installID },
    deviceFacts: { links.campaignFacts },  // acq_*, last_link_* and days_since_link_open
    placements: [],
    record: setup.campaignRecord(analytics.track)
)
setup.connect(campaigns)
setup.start()                             // recording and attribution, once
links.handle(url: url)                    // every URL the app opens (also tells the attribution)
Task { await setup.refresh() }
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
    fetcher: stack.campaignSource(fallback: stack.bundledCampaignSource()),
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
import AppGrowStackCore
import ConfigAppGrowStack
import ConfigCore

let config = stack.startConfig(                  // also installs RemoteConfigValues.current
    source: stack.configSource(fallback: BundledConfigSetSource(resource: "config")),
    bundled: .bundled("config"),
    assignment: await stack.configAssignment(),   // appTransactionID, else the install id
    record: { event in analytics.track(event.name, event.parameters) }
)

Task { await stack.me.refresh() }
```

```swift
import CampaignAppGrowStack
import CampaignWebKit

@MainActor let host = stack.remoteScreenHost(purchases: purchases,
                                             record: { event in analytics.track(event.name, event.props) })
@MainActor let runtime = stack.campaignRuntime(campaigns: campaigns, host: host)
runtime.facts.provide("habit_name") { .string(habits.current.name) }
Task { await runtime.refresh() }

let tappedAt = ContinuousClock.now
Task {
    if await runtime.register("locked_feature", source: "limit", tappedAt: tappedAt) == .skipped { showBuiltInPaywall() }
}
```

開くボタンが見えている間、画面を持つ。キャンペーンは下見だけで、`register` で出すまで何も記録せず数えない。閉じた後も持ち続けるので、次のタップではすぐに出る。

```swift
await runtime.visible("locked_feature", source: "limit")
```

1人ずつに合わせて中身を組む画面には、アプリのサーバーが出す利用者のトークンが要る。ホストはトークンを `AppGrowStack-User` に入れて `POST /v1/ai/surfaces` に送り、その人が中身を報告した時は `POST /v1/ai/calls/:call/feedback` にも送る。中身は `stack.adopt(_:)` で決まった人ごとに取っておく。`userToken:` を渡さないか、人が決まっていなければ、その画面は決まった中身を出す。

```swift
@MainActor let host = stack.remoteScreenHost(purchases: purchases,
                                             userToken: { try? await session.userToken() },
                                             record: { event in analytics.track(event.name, event.props) })
await runtime.prepareSurface("week_review", source: "home")
```

`TalkAppGrowStack` の `stack.talk(userToken:)` も、同じトークンと宛先を使う（[Talk](talk.ja.md)）。

サインアウトの時は、先にアプリのセッションとアプリの値を切り替え、その後でつなぐ型に伝える。`forgetPerson()` が忘れるのは人だけで、価格・初回起動の時刻・割り当ては残る。

```swift
try await store.signOut()
stack.forgetPerson()
```

別の人がサインインした時は、新しいセッションに替わった後で `stack.adopt(_:)` を呼ぶ。`adopt` を先に呼ぶと、前の人のトークンで次の人の中身を頼むおそれがある。どちらを呼んでも、前の人の中身を消し、`surface` を持つ画面を開いていたら閉じ、出ているカードの中身を組み直す。同じ人をもう一度 `adopt` しても何も変わらない。

## API

主な型。

| 型 | 役割 |
|---|---|
| `AppGrowStack` | どのコネクタも読む1つの値。公開キー・環境・install id・アプリ・端末のハッシュ・群れ・値段の段階・`activity` |
| `AppGrowStackServer`・`AppGrowStackApp` | どのサーバーとやり取りするかと、コネクタが伝えるビルド |
| `AppGrowStackStorage`・`AppGrowStackDeviceStore`・`AppGrowStackMeStore` | 起動をまたいで持つ物。`Memory…`はテストとプレビュー用 |
| `AppGrowStackHTTP` | コネクタの要求を送る（既定は`URLSessionAppGrowStackHTTP`）。テストではフェイクを渡す |
| `AppGrowStackAnswer` | どのコネクタも答えの状態をこの表で読む |
| `AppGrowStackAssignment`・`AppGrowStackStorefront` | 案を割り当てるidと、その人の値を読む時に送るストアの国 |
| `AppGrowStackMe`・`AppGrowStackMeSaved` | その人のグループ・値段の段階・権利・オファーの期間を1つの要求で読む物と、保存した値 |
| `AppGrowStackPriceExperiment` | その人の値段の実験（`experiment`・`variant`・`layer`・`propensity`） |
| コネクタの型 | `AppGrowStackCampaignSetFetcher`・`AppGrowStackConfigSetSource`・`AppGrowStackAttributionResolver`・`AppGrowStackNotificationOpenReporter`・`AppGrowStackSessionSink`・`AppGrowStackReplaySink`・`AppGrowStackLiveConnector`・`AppGrowStackSupportTransport`・`AppGrowStackScreenBundleFetcher`。上の表の`stack.…`で作る |
