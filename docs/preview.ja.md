# Preview

組織のプレビューのカタログを読み、全部の画面・型・キャンペーンの案・お知らせを本物の端末と同じ出し方で開く。内部のテスターにだけ配るプレビュー用アプリが使う。

## Features

- **1つのカタログ。** `PreviewCatalog`は、プロジェクトごとのsandboxとproductionのキャンペーン・例のデータ付きの画面・画面を変える実験の案・お知らせ・テーマのCSS・型の例を持つ。人のデータは持たない
- **案ごとの画面。** `PreviewScreenChoice.choices(for:params:experiments:)`は、キャンペーンの画面を、組の既定の画面と、その後に続く実験の案ごとの画面にする。順はカタログの順
- **例のデータ。** `RemoteScreenFixture`と`RemoteScreenFixtureSetup`（`CampaignCore`）は、例の値段と値で画面を開く。`RemoteScreenFixturePurchasing`は購入に`cancelled`、復元に`nothing`を返す
- **型のテーマ。** `PreviewTheme.applying(_:to:)`は、プロジェクトのテーマのCSSを型の`<style data-ags-theme>`に入れる
- **つなぐ。** `PreviewAppGrowStack.pair(url:)`はQRの10分のリンクを読み、端末のトークンをKeychain（この端末だけ）に置く。カタログは`ETag`で読み、型とバンドルはsha256で確認する
- **アプリと同じ出し方。** `PreviewAppGrowStack.opening(_:in:lang:)`と`opening(_:example:css:lang:)`は`PreviewScreenOpening`を返す。中身は確認したバンドル（型はプロジェクトのテーマを入れた物）・要求・例のデータ。`host()`が作る`RemoteScreenHost`は、製品のアプリと同じシート・閉じるボタン・inlineの枠で出す。画面のsetupは`RemoteScreenFixtureSetup`と同じになる
- **sandboxだけ。** productionのビルドはつながず、読まない。何も計測しない。画面の記録には`PreviewAppGrowStack.discard`を渡す

## Quick Start

```swift
import PreviewAppGrowStack
import PreviewCore
import CampaignCore

let preview = PreviewAppGrowStack(deviceName: UIDevice.current.name)
try await preview.pair(url: scannedURL)
let catalog = try await preview.catalog()
let project = catalog.projects[0]
let campaign = project.stages.sandbox!.campaigns[0]
let choices = project.choices(for: campaign)
let screen = project.screens(choices[0].screen)[0]
let opening = try await preview.opening(screen, in: project, lang: "en")
_ = await opening.host().present(opening.request)
```

## API

| 型 | 中身 |
|---|---|
| `PreviewCatalog`（`PreviewCore`） | カタログとその部分（`PreviewProject`・`PreviewCampaign`・`PreviewScreen`・`PreviewExperiment`・`PreviewNotice`・`PreviewPattern`） |
| `PreviewScreenChoice`（`PreviewCore`） | キャンペーンで出す1つの画面と、その実験と案 |
| `PreviewTheme`（`PreviewCore`） | 型のHTMLにテーマのCSSを入れる |
| `RemoteScreenFixtureSetup`・`RemoteScreenFixture`・`RemoteScreenFixturePurchasing`（`CampaignCore`） | 例のデータで画面を開く |
| `PreviewAppGrowStack`（`PreviewAppGrowStack`） | 端末をつなぎ、カタログ・型・バンドルを読む |
| `PreviewScreenMapping`（`PreviewAppGrowStack`） | カタログの画面・型・例のデータを`RemoteScreenSpec`と`RemoteScreenFixture`にする |
| `PreviewScreenOpening`（`PreviewAppGrowStack`） | 例のデータで開ける1つの画面か型と、それを出す`RemoteScreenHost` |
