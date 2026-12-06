# Notices

アプリの中に後から読み返せるお知らせの一覧を置き、ベルに未読の数を出し、大事なお知らせを起動時に1回だけ見せる。

[English](notices.md)

運営からのお知らせ・新しい機能・メンテナンスと障害・問い合わせの返事が、同じ一覧に届きます。
既読はサーバーが持つので、機種を替えても続きます。

## 機能

- **ベルとバッジ。** `NoticeBell` は上のバーの右端に置きます。角の赤いバッジに未読の数を出します（99より上は `99+`）。タップすると一覧をシートで開くか、渡した `action:` を呼びます
- **後から読める一覧。** `NoticeList` は1件を1行で出します。種類の丸いアイコン・タイトル（未読のときは太字と点）・本文の1行・日付（今日は時刻、昨日、1週間の中は曜日、それより前は月/日）。1件を開くと既読になり、一覧を開いただけでは既読にしません。「すべて既読」は先に確認します
- **詳しい画面。** `NoticeDetail` は日付・タイトル・大きな画像・本文（短いMarkdown）・リンクのボタン1つを出します
- **起動時の大事なお知らせ。** `.importantNoticeCard(_:)` がサーバーの枚を1回出します。画像のある新しい機能は、大きな画像と主なボタン1つの下からのシート。画像の無い物とメンテナンスは「OK」のボタン1つの小さなダイアログ。出すか閉じると既読になります
- **プッシュから開く。** `route` が `notices/<id>` のプッシュは、`open(id, from: .push)` でそのお知らせを開き、`.noticeDetail(_:)` が出します
- **アプリのテーマ。** `NoticeTheme` は主な色・バッジ・背景・文字の色、角の丸み、書体を受けます。文言は英語と日本語
- **通信が無くても出る。** 最後の一覧を端末に保存するので、通信の前にバッジが出ます
- **計測。** `notice_shown`・`notice_opened`・`notice_link_tapped` を `NoticeEvents` に渡します。アプリの計測に流します

## Quick Start

```swift
import NoticesAppGrowStack
import NoticesCore
import NoticesSwiftUI
import SwiftUI

@MainActor let notices = AppNotices(
    source: stack.noticeSource(),
    events: NoticeEventsClosure { event in analytics.track(name: event.name, props: event.props) }
)

struct HomeView: View {
    var body: some View {
        NavigationStack {
            Text("Home")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NoticeBell(notices: notices, onLink: { link in router.open(link) })
                    }
                }
        }
        .importantNoticeCard(notices, onLink: { link in router.open(link) })
        .noticeDetail(notices, onLink: { link in router.open(link) })
        .noticeTheme(NoticeTheme(accent: .orange, cornerRadius: 16))
        .task { await notices.refresh() }
    }
}

func didTapPush(route: String) {
    guard let id = NoticeRoute.noticeID(fromRoute: route) else { return }
    Task { await notices.open(id, from: .push) }
}
```

### サーバーにつなぐ

`NoticesCore` はどの `NoticeSource` でも受けます（アプリに同梱するお知らせは `StaticNoticeSource`）。AppGrowStackのサーバーから読むときは、`NoticesAppGrowStack` の `stack.noticeSource()` を使います（[AppGrowStackのコネクタ](appgrowstack.ja.md)）。

## API

主な型。

| 型 | 中身 |
|---|---|
| `AppNotices` | このインストールのお知らせ。`notices`・`unreadCount`・`card`・`presented`・`refresh(force:)`・`markRead(_:)`・`markAllRead()`・`open(_:from:)`・`closeDetail()`・`cardShown()`・`cardDismissed()`・`shown(_:surface:)`・`linkTapped(_:)` |
| `Notice`・`NoticeKind`・`NoticeImportance`・`NoticeImage`・`NoticeLink`・`NoticeFeed` | お知らせ1件と、サーバーが返す一覧 |
| `NoticeSource`・`NoticeStore` | お知らせの取得元と、最後の一覧の保存先（`UserDefaultsNoticeStore`・`MemoryNoticeStore`） |
| `NoticeEvents`・`NoticeEvent` | 3つの出来事。`name` と `props` を持つ |
| `NoticeRoute` | プッシュの `route` からお知らせのidを読む |
| `NoticeBell`・`NoticeBadge`・`NoticeList`・`NoticeRow`・`NoticeDetail`・`ImportantNoticeCard`（`NoticesSwiftUI`） | 画面 |
| `.importantNoticeCard(_:onLink:)`・`.noticeDetail(_:onLink:)`・`.noticeTheme(_:)` | 起動時の枚・プッシュから開いたお知らせ・テーマのmodifier |
