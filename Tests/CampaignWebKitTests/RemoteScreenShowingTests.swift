import CampaignCore
import CampaignTesting
@testable import CampaignWebKit
import Testing

@MainActor
struct RemoteScreenShowingTests {
    @Test func theReportedTimesAreThoseOfTheShowing() async {
        let clock = ManualRemoteScreenClock(nowMs: 1000)
        var reports: [RemoteScreenPresented] = []
        let showing = RemoteScreenShowing(screen: "plans", render: .opened, miss: .notPrepared) { reports.append($0) }
        clock.advance(ms: 40)
        #expect(await showing.present(clock: clock) {
            clock.advance(ms: 250)
            return true
        })
        #expect(reports == [RemoteScreenPresented(screen: "plans", render: .opened, miss: .notPrepared, readyAtMs: 1040, presentAtMs: 1040,
                                                  presentedAtMs: 1290)])
    }

    @Test func aRefusedShowingIsReportedOnceAsAFallback() async {
        let clock = ManualRemoteScreenClock(nowMs: 1000)
        var reports: [RemoteScreenPresented] = []
        let showing = RemoteScreenShowing(screen: "plans", render: .opened, miss: .notPrepared) { reports.append($0) }
        #expect(await !showing.present(clock: clock) { false })
        #expect(reports == [RemoteScreenPresented(screen: "plans", render: .fallback, miss: .notPrepared, fallbackReason: .noPresenter,
                                                  presentAtMs: 1000)])
    }
}
