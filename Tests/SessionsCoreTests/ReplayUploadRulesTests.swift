import Testing
@testable import SessionsCore

struct ReplayUploadRulesTests {
    private func step(mode: SessionReplayMode = .record, priority: Bool = false, hasToken: Bool = true,
                      network: SessionReplayRecorder.Network = .unmetered, used: Int = 0, bytes: Int = 100) -> SessionRules.ReplayUploadStep {
        SessionRules.replayUploadStep(mode: mode, priority: priority, hasToken: hasToken, network: network,
                                      meteredUsedToday: used, segmentBytes: bytes, meteredDailyBytes: 1000)
    }

    @Test func recordedSessionsSendOnWifiAndOnMobileData() {
        #expect(step() == .send)
        #expect(step(network: .metered) == .send)
    }

    @Test func mobileDataStopsAtTheDailyCap() {
        #expect(step(network: .metered, used: 950) == .stop)
        #expect(step(network: .unmetered, used: 950) == .send)
    }

    @Test func bufferedSessionsWaitForPriorityAndEverySessionWaitsForItsToken() {
        #expect(step(mode: .buffer) == .skipSession)
        #expect(step(mode: .buffer, priority: true) == .send)
        #expect(step(hasToken: false) == .skipSession)
        #expect(step(network: .offline) == .stop)
    }

    @Test func answersMapToOneAction() {
        #expect(SessionRules.replayUploadAnswer(status: 204) == .stored)
        #expect(SessionRules.replayUploadAnswer(status: 403) == .dropSession)
        #expect(SessionRules.replayUploadAnswer(status: 404) == .dropSession)
        #expect(SessionRules.replayUploadAnswer(status: 401) == .retryLater)
        #expect(SessionRules.replayUploadAnswer(status: 429) == .retryLater)
        #expect(SessionRules.replayUploadAnswer(status: 503) == .retryLater)
        #expect(SessionRules.replayUploadAnswer(status: 413) == .dropSegment)
    }
}
