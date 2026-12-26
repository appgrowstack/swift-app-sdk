# Talk

利用者が自分の言葉で書いた文を送り、答えをカードで1枚ずつ受け取って、アプリの画面で表示する。

[English](talk.md)

チャットの答えは、読む文章になります。Talkの答えは、言う言葉・手順・選択肢・日時の付いた予定・次の質問などの、型の決まったカード数枚です。カードの見た目はアプリが作ります。

## 機能

- **9種類のカード。** `TalkCard` はenumです。`reflect`・`lines`・`steps`・`options`・`tip`・`plan`・`summary`・`ask`・`help` があります。このバージョンが知らないカードは飛ばします
- **カードは1枚ずつ届く。** `answers(to:)` は `TalkAnswer` の流れです。どの値にも、それまでに届いた全部のカードが入っています
- **相談先は消えない。** 途中で失敗しても、届いたカードは残ります。そのまま表示してください。`help` は必ず残します
- **理由が分かる。** `TalkFailure` は `offline`・`limited`・`signedOut`・`unavailable` です。20秒で終わらない答えは `unavailable` になります
- **会話は端末が持つ。** サーバーは覚えません。前のやりとりは `past`、もう聞いた事は `notes` で渡します。`TalkAsk` は新しい物だけを残し、長い文を切ります
- **外部の依存なし。** Foundationだけを使います

## はじめに

```swift
import SwiftUI
import TalkCore

struct AdviceView: View {
    let client: TalkClient
    @State private var answer = TalkAnswer()

    var body: some View {
        List(answer.cards, id: \.self) { card in
            switch card {
            case .lines(let card): ForEach(card.items, id: \.self) { Text($0.line) }
            case .help(let card): ForEach(card.links, id: \.self) { Link($0.label, destination: $0.url) }
            default: Text(card.plainText)
            }
        }
        .task {
            let ask = TalkAsk(task: "consult", text: "I go quiet at dinners", lang: "en", now: .now)
            for await latest in client.answers(to: ask) { answer = latest }
        }
    }
}
```

続ける時は、最初の呼び出しを `thread`、1つ前の呼び出しを `after` に渡します。

```swift
let next = TalkAsk(task: "consult", text: reply, lang: "en", now: .now,
                   past: [.init(text: first, cards: answer.cards)],
                   turn: answer.call.map { .init(thread: $0, after: $0) })
```

相談先へのリンクは、画面にいつも置いてください。通信が無い時は、カードが1枚も届きません。

### サーバーにつなぐ

`TalkTransport` がサーバーにつなぐためのprotocolです。AppGrowStackのサーバーにつなぐ時は、`TalkAppGrowStack` を足して `stack.talk(userToken:)` を呼びます（[AppGrowStackのコネクタ](appgrowstack.ja.md)）。

## API

主な型。

| 型 | 役割 |
|---|---|
| `TalkClient` | 頼んで、答えを流れで返す |
| `TalkAsk`・`TalkAsk.Past`・`TalkAsk.Turn` | 利用者の文、前のやりとり、どの答えの続きか |
| `TalkAnswer`・`TalkFailure` | それまでのカードと、終わり方 |
| `TalkCard` | カード1枚。`plainText` が中の言葉 |
| `TalkTransport` | サーバーとの間のprotocol |
