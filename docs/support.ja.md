# Support

小さなアプリにアプリの中のサポートを足す。答えるのに要る情報を添える問い合わせのフォームと、書く前に探せるヘルプの記事。

[English](support.md)

問い合わせは選んだtransportへ送ります。サポートのアドレスへのメールか、利用者の問い合わせと返事もアプリの中に持ってくるサポートのサーバーです。

## 機能

- **書く前に答える。** 入力の途中で、もう答えになっている記事をフォームに出します（`HelpSearch` は日本語のような空白の無い言葉も探せます）
- **情報を添える。** アプリのバージョン・ビルド・OS・端末のモデル・配布元・購読の状態・フォームを開いた画面・記録したセッション・直近の出来事（型のまま）・出したキャンペーン。アプリのほかの所で利用者が書いた文は入れません
- **単体で動く。** `MailSupportTransport` は本文の下に情報を読める行で付けたメールを開きます。`BundledHelpArticles` はアプリに同梱した記事を読みます
- **できることはtransportが決める。** `SupportTransport` はできることを `capabilities` で返します。返事があれば利用者の問い合わせの一覧を出し、`SupportCenter.unreadCount` をバッジに使えます。画像があればフォームでスクリーンショットを4枚まで受け、メタデータを外した5MB以下のJPEGにします。できない物は画面に出しません
- **9つの言語を入れてある。** 画面の文言は英語・日本語・韓国語・簡体字・繁体字・スペイン語・ブラジルのポルトガル語・ドイツ語・フランス語。`SupportStrings.forLanguage` が `SupportCenter.lang` から選びます。ほかの言語は自分の `SupportStrings` を渡します
- **書いた文を画面の録画から隠せる。** 件名・本文・メール・返事の入力欄と、問い合わせのタイトル・メッセージを `supportPrivateContent { part, content in … }` に渡します。アプリはそれを録画のSDKのマークで包みます（`SessionsSwiftUI`なら `AnyView(content.sessionMask())`）。問い合わせの機能は録画のSDKを知りません
- **外部の依存なし。** Foundation・ImageIO・Observation（メールを開くときだけUIKitかAppKit）。SwiftUIは `SupportSwiftUI` の中だけです

### 文言

`SupportStrings.english` と `.japanese` を持っていて、`SupportStrings.forLanguage(_:)` がそのどちらかを選びます。
ほかの言語は `.english` をコピーし、アプリの文字列のカタログから項目を差し替えて `strings:` に渡します。

## はじめに

```swift
import SupportCore
import SupportSwiftUI
import SwiftUI

@MainActor let support = SupportCenter(
    transport: MailSupportTransport(to: "support@example.com"),
    articles: BundledHelpArticles(resource: "help"),      // help.json in the app bundle
    lang: "en",
    context: { screen in
        SupportContext.current(channel: .appStore, isPremium: false, screen: screen)
    }
)

struct SettingsView: View {
    var body: some View {
        List {
            NavigationLink("Help") { HelpArticlesView(center: support, screen: "settings") }
                .badge(support.unreadCount)
            // Or straight to the form, e.g. from the subscription screen
            NavigationLink("Contact us") {
                SupportFormView(center: support, screen: "settings", category: .billing)
            }
        }
    }
}
```

返事のあるtransportなら、前面に戻ったときに `await support.refresh()` を呼んで新しい返事を読みます。

### サーバーにつなぐ

この機能は単体で使えます。AppGrowStackのサーバーにつなぐときは、送り先をここで書く代わりに、[AppGrowStackのコネクタ](appgrowstack.ja.md)から対応するproductを足します。

## API

主な型。

| 型 | 役割 |
|---|---|
| `SupportCenter` | 問い合わせのビューが読む状態。そのインストールの問い合わせ・ヘルプの記事・未読の返事 |
| `SupportTransport` | 問い合わせの送り先。`MailSupportTransport`はメールを開き、コネクタはサーバーに送る |
| `HelpArticleSource`・`HelpSearch`・`BundledHelpArticles` | 書く前に探すヘルプの記事 |
| `SupportContext` | どの問い合わせにも付ける情報 |
| `SupportFormView`・`SupportTicketsView`・`SupportThreadView`・`HelpArticlesView`・`SupportStrings`（`SupportSwiftUI`） | ビューと、9つの言語の文言 |
| `SupportPrivatePart` | 本人が書いた物を持つ部分。録画のマスクに使う |
