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
        await showing.present(clock: clock) { clock.advance(ms: 250) }
        #expect(reports == [RemoteScreenPresented(screen: "plans", render: .opened, miss: .notPrepared, readyAtMs: 1040, presentAtMs: 1040,
                                                  presentedAtMs: 1290)])
    }
}
