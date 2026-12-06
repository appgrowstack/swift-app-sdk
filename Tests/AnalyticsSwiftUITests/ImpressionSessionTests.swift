import Foundation
import AnalyticsCore
import AnalyticsTesting
import Testing
@testable import AnalyticsSwiftUI

@MainActor
@Suite("画面の出来事を集計に繋ぐ")
struct ImpressionSessionTests {

    private let noWait: @Sendable (TimeInterval) async -> Void = { _ in }

    private func make(_ recorder: RecordingAnalytics, dwell: TimeInterval = 1) -> ImpressionSession {
        ImpressionSession(
            event: Screen(),
            client: recorder,
            tracker: ImpressionTracker(dwell: dwell),
            sleep: noWait
        )
    }

    @Test("現れて滞在したら 1 回")
    func firesOnce() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.appeared()
        await session.settled()

        #expect(recorder.count(of: "screen_shown") == 1)
    }

    @Test("同じ露出で onAppear が二度来ても増えない")
    func doesNotDoubleFireOnReentry() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.appeared()
        await session.settled()
        session.appeared()
        await session.settled()

        #expect(recorder.count(of: "screen_shown") == 1)
    }

    @Test("滞在しきる前に消えたら送らない")
    func doesNotFireWhenDismissedEarly() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.appeared()
        session.disappeared()
        await session.settled()

        #expect(recorder.names.isEmpty)
    }

    @Test("画面から外れて戻ってきたら、また数える")
    func firesAgainInANewEpisode() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.appeared()
        await session.settled()
        session.disappeared()
        session.appeared()
        await session.settled()

        #expect(recorder.count(of: "screen_shown") == 2)
    }

    @Test("背面に回っている間は数えない")
    func doesNotFireInBackground() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.appeared()
        session.sceneChanged(isActive: false)
        await session.settled()

        #expect(recorder.names.isEmpty)
    }

    @Test("前面に戻ったら再集計する")
    func firesAfterReturningToForeground() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.appeared()
        session.sceneChanged(isActive: false)
        await session.settled()
        session.sceneChanged(isActive: true)
        await session.settled()

        #expect(recorder.count(of: "screen_shown") == 1)
    }

    @Test("スクロールで流れていったら送らない")
    func doesNotFireWhenScrolledAway() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.visibilityChanged(isVisible: true)
        session.visibilityChanged(isVisible: false)
        await session.settled()

        #expect(recorder.names.isEmpty)
    }

    @Test("スクロールで見えて留まったら 1 回")
    func firesWhenScrolledIntoView() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.visibilityChanged(isVisible: true)
        await session.settled()

        #expect(recorder.count(of: "screen_shown") == 1)
    }

    @Test("同じ露出の中で見え隠れしても増えない")
    func doesNotFireAgainWithinTheSameEpisode() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        session.visibilityChanged(isVisible: true)
        await session.settled()
        for _ in 0..<5 {
            session.visibilityChanged(isVisible: false)
            session.visibilityChanged(isVisible: true)
            await session.settled()
        }

        #expect(recorder.count(of: "screen_shown") == 1)
    }

    @Test("真偽値の合図は、面積のしきい値で知らせずに止まらない")
    func booleanSignalIsNotGatedByAnAreaThreshold() async {
        let recorder = RecordingAnalytics()
        let session = ImpressionSession(
            event: Screen(),
            client: recorder,
            tracker: ImpressionTracker(threshold: 1.5, dwell: 1),
            sleep: noWait
        )

        session.appeared()
        await session.settled()

        #expect(recorder.count(of: "screen_shown") == 1)
    }

    @Test("数えたことは外から見える")
    func exposesWhetherItFired() async {
        let recorder = RecordingAnalytics()
        let session = make(recorder)

        #expect(session.hasFired == false)
        session.appeared()
        await session.settled()
        #expect(session.hasFired == true)
    }
}

private struct Screen: AnalyticsEvent {
    var name: String { "screen_shown" }
    var parameters: [String: AnalyticsValue] { [:] }
    var kind: EventKind { .screen }
    var dedup: DedupScope { .always }
}
