# Review

画面の外のコードから、画面が止まっているときだけ、iOSのApp Storeの評価のダイアログを開く。

[English](review.md)

`RequestReviewAction` はSwiftUIの環境の中にしか無いので、頼むと決めるコードからは呼べません。
`ReviewRequestBridge` がそのコードからビューへ依頼を1つ運び、ビューがiOSを呼びます。
いつ・誰に・何回頼むかはSDKでは決めません。アプリかキャンペーンが決めます。

## 機能

- **iOSのダイアログだけ。** ビューから `RequestReviewAction` を呼びます。自前のダイアログ・前置き・満足度での分岐・見返りはありません
- **画面が空いているときだけ。** 依頼は画面が止まったまま1.8秒たつのを待ちます。その間にアプリが前面から外れるか、画面の上に何かが出たら取りやめます
- **結果が分かる。** `requestSystemPrompt()` は `ReviewAskOutcome` を返します。`.requested` か、理由の `ReviewAbandonment`（`noHost`・`alreadyPending`・`sceneInactive`・`obstructed`・`interrupted`）付きの `.abandoned` です
- **「レビューを書く」のリンク**（`WriteReviewLink`）。本人がタップする設定の行に置きます。`AppStoreID` は数字だけを受けるので、仮の文字列がリンクになりません
- **外部の依存なし。** StoreKitとSwiftUIは `ReviewSwiftUI` の中だけです。`ReviewCore` はFoundationだけを使います

## はじめに

```swift
import ReviewCore
import ReviewSwiftUI
import SwiftUI

struct ContentView: View {
    @State private var review = ReviewRequestBridge()
    @State private var isSheetPresented = false

    var body: some View {
        VStack(spacing: 16) {
            Button("Finish") {
                Task {
                    // Call this when your own rule decides to ask.
                    let outcome = await review.requestSystemPrompt()
                    if case let .abandoned(reason) = outcome {
                        print("Not asked:", reason.rawValue)
                    }
                }
            }
            if let id = AppStoreID("1234567890") {
                Link("Rate on the App Store", destination: WriteReviewLink.url(for: id))
            }
        }
        // Apply once, near the root. Pass true while a sheet or dialog is showing.
        .reviewRequests(review, suppressed: isSheetPresented)
    }
}
```

### サーバーにつなぐ

この機能は単体で使えます。AppGrowStackのサーバーにつなぐときは、送り先をここで書く代わりに、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 役割 |
|---|---|
| `ReviewRequestBridge`（`ReviewSwiftUI`） | ビューの外のコードから、システムの評価の依頼をビューに運ぶ |
| `ReviewAskOutcome`・`ReviewAbandonment` | 依頼がどうなったか |
| `WriteReviewLink`・`AppStoreID` | App Storeのレビューを書くページへのリンク |
