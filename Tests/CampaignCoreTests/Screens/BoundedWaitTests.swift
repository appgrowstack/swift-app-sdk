@testable import CampaignCore
import Testing

@MainActor
struct BoundedWaitTests {
    @Test func workThatEndsInTimeIsFinished() async {
        #expect(await BoundedWait.finished(within: 60_000, clock: SystemRemoteScreenClock()) {})
    }

    @Test func workThatNeverEndsIsLeftBehind() async {
        let finished = await BoundedWait.finished(within: 20, clock: SystemRemoteScreenClock()) {
            try? await Task.sleep(for: .seconds(600))
        }
        #expect(!finished)
    }
}
