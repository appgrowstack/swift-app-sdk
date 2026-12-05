# Launch

起動のときに何をどの順に出すかを1か所で決める。

[English](launch.md)

何を出すかは、SDKでは決めません。アプリかお知らせかキャンペーンが決めます。
`LaunchQueue` は、アプリの起動の画面が重ならないようにします。

## 機能

- **起動に出す物の順番を1か所で。** `LaunchQueue` は今出す物を答えます。1度に1つ、オンボーディングが先、オンボーディングの後は大事なお知らせを出さない、ペイウォールの後は待たせる、続けて出す物は1回の起動で1つまで。この起動で出さない物は `held` に残ります
- **大事なお知らせも同じ順番に入る。** 大事なお知らせの枚（[お知らせ](notices.ja.md)）は `notice` の枠を使います
- **依存なし。** `AppLaunchCore` はFoundationだけを使い、順番は純粋な関数なので、macOSの `swift test` で動きます

## Quick Start

```swift
import AppLaunchCore
import NoticesCore
import NoticesSwiftUI
import SwiftUI

enum LaunchScreen: LaunchItem {
    case onboarding, notice

    var slot: LaunchSlot {
        switch self {
        case .onboarding: .onboarding
        case .notice: .notice
        }
    }
}

struct RootView: View {
    let notices: AppNotices
    @State private var launch = LaunchQueue<LaunchScreen>()

    var body: some View {
        Text("Home")
            .task {
                await notices.refresh()
                if notices.card != nil { launch.add(.notice) }
                if case let .present(screen) = launch.next { launch.presented(screen) }
            }
            .importantNoticeCard(notices)
            .onChange(of: notices.card) { _, card in
                if card == nil { launch.dismissed(.notice) }
            }
    }
}
```

### サーバーにつなぐ

この機能は単体で動きます。AppGrowStackのサーバーにつなぐときは、ここで配線せず、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 中身 |
|---|---|
| `LaunchQueue` | 起動に出す物を1つずつ決める。`LaunchItem` を渡すと `LaunchStep` を答える |
| `LaunchItem`・`LaunchSlot` | 起動に出せる物を表すアプリの型と、優先の枠（`onboarding`・`notice`・`followUp`・`sheet`） |
