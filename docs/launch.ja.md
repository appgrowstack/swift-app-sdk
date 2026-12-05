# Launch

キャンペーンの値からお知らせのカードを表示し、起動のときに何をどの順に出すかを1か所で決める。

[English](launch.md)

どのバージョンで何を誰に出すかは、SDKでは決めません。アプリかキャンペーンが決めます。
この機能はカードを表示し、アプリの起動の画面が重ならないようにします。

## 機能

- **お知らせのカード1枚。** `WhatsNewCard` は上の半分から6割にイラストを置き、その下に見出し・1行・ボタン1つ・閉じるボタンを置きます。「視差効果を減らす」に従います
- **値をそのまま読む。** `WhatsNewCardContent`（`headline`・`body`・`image`・`primary_label`）と `WhatsNewImage`（アセットの名前か、サイズ付きのHTTPSの画像）は、キャンペーンのJSONの値をそのまま読みます
- **イラストを自分で作れる。** `art:` を渡すと、動くイラストなどを自分で作れます。「視差効果を減らす」がオンのときは止まるように伝えます（`WhatsNewArtContext.animates`）。渡さないときは `WhatsNewImageView` が画像を表示します
- **起動のときの順番を1つに。** `LaunchQueue` が、いま何を出すかを答えます。1つずつ・オンボーディングが先・オンボーディングの後はお知らせを捨てる・ペイウォールの後は次の起動に回す・後に続く物は1回の起動で1つまで。この起動で出さない物は `held` に残ります
- **英語と日本語のラベル。** `WhatsNewLabels` で差し替えられます
- **外部の依存なし。** `AppLaunchCore` はFoundationだけを使い、順番の計算は副作用が無いので、macOSの `swift test` で確かめられます

## はじめに

```swift
import AppLaunchCore
import SwiftUI
import WhatsNewUI

enum LaunchScreen: LaunchItem {
    case onboarding, whatsNew

    var slot: LaunchSlot {
        switch self {
        case .onboarding: .onboarding
        case .whatsNew: .whatsNew
        }
    }
}

struct RootView: View {
    @State private var launch = LaunchQueue<LaunchScreen>([.whatsNew])

    // In an app with campaigns, these values come from the campaign.
    private let card = WhatsNewCardContent(
        headline: "Dark mode is here",
        body: "Turn it on in Settings."
    )

    var body: some View {
        Text("Home")
            .onAppear(perform: showNext)
            .sheet(isPresented: showsWhatsNew) {
                WhatsNewCard(card, onPrimary: close, onClose: close)
            }
    }

    private var showsWhatsNew: Binding<Bool> {
        Binding(get: { launch.presenting == .whatsNew }, set: { if !$0 { close() } })
    }

    private func showNext() {
        if case let .present(screen) = launch.next { launch.presented(screen) }
    }

    private func close() {
        launch.dismissed(.whatsNew)
        showNext()
    }
}
```

### サーバーにつなぐ

この機能は単体で使えます。AppGrowStackのサーバーにつなぐときは、送り先をここで書く代わりに、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 役割 |
|---|---|
| `LaunchQueue` | 起動の時に何を出すかを1つずつ決める。`LaunchItem`を渡すと`LaunchStep`で答える |
| `LaunchItem`・`LaunchSlot` | 起動の時に出すかもしれない物を表すアプリの型と、優先の順 |
| `WhatsNewCardContent`・`WhatsNewImage` | カードに出す物。`whats_new`のキャンペーンの値 |
| `WhatsNewCard`・`WhatsNewImageView`・`WhatsNewLabels`（`WhatsNewUI`） | カードのビュー・イラスト・ボタンの文言 |
