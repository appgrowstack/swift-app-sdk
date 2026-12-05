import Foundation
import NoticesCore
@testable import NoticesSwiftUI
import Testing

struct NoticeTextTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()
    let now = Date(timeIntervalSince1970: 1_765_000_000)

    @Test func badgeCapsAtNinetyNine() {
        #expect(NoticeText.badge(0) == nil)
        #expect(NoticeText.badge(7) == "7")
        #expect(NoticeText.badge(99) == "99")
        #expect(NoticeText.badge(100) == "99+")
    }

    @Test func datesGoFromTimeToYesterdayToWeekdayToMonthDay() {
        let ja = Locale(identifier: "ja_JP")
        #expect(NoticeText.date(now.addingTimeInterval(-60), now: now, calendar: calendar, locale: ja).contains(":"))
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        #expect(NoticeText.date(yesterday, now: now, calendar: calendar, locale: ja) == NoticeText.yesterday)
        let fourDays = calendar.date(byAdding: .day, value: -4, to: now)!
        #expect(NoticeText.date(fourDays, now: now, calendar: calendar, locale: ja).hasSuffix("曜日"))
        let month = calendar.date(byAdding: .day, value: -20, to: now)!
        let text = NoticeText.date(month, now: now, calendar: calendar, locale: ja)
        #expect(text.contains("(") && text.hasSuffix(")"))
    }

    @Test func excerptIsTheFirstPlainLine() {
        #expect(NoticeText.excerpt("**週の終わり**に、まとめます。\n\n設定から見られます。") == "週の終わりに、まとめます。")
        #expect(NoticeText.excerpt("") == "")
    }

    @Test func cardStyleFollowsKindAndImage() {
        let base = Date(timeIntervalSince1970: 0)
        let image = NoticeImage(url: URL(string: "https://example.com/a.png")!, width: 4, height: 3)
        let feature = Notice(id: "f", kind: .feature, importance: .important, title: "t", body: "b", image: image, publishedAt: base, endsAt: base)
        let plain = Notice(id: "p", kind: .feature, importance: .important, title: "t", body: "b", publishedAt: base, endsAt: base)
        let maintenance = Notice(id: "m", kind: .maintenance, importance: .important, title: "t", body: "b", image: image, publishedAt: base, endsAt: base)
        #expect(ImportantNoticeCardStyle.of(feature) == .sheet)
        #expect(ImportantNoticeCardStyle.of(plain) == .modal)
        #expect(ImportantNoticeCardStyle.of(maintenance) == .modal)
    }

    @Test func everyKindHasALabelAndSymbol() {
        for kind in NoticeKind.allCases {
            #expect(!NoticeText.kind(kind).isEmpty)
            #expect(!NoticeText.symbol(kind).isEmpty)
        }
    }
}
