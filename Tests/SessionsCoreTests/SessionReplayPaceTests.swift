import Testing
@testable import SessionsCore

struct SessionReplayPaceTests {
    @Test("Without cost or bytes, a frame every 2 seconds and triggers after 0.3 seconds")
    func idle() {
        let pace = SessionReplayPace()
        #expect(pace.intervalMs(live: false) == 2000)
        #expect(pace.eventGapMs(live: false, nowMs: 0) == 300)
        #expect(pace.intervalMs(live: true) == 500)
    }

    @Test("Frames that cost 75ms, as on real iPhones, stretch only the idle frames; taps and new screens still come after 0.3 seconds")
    func costlyIdleButQuickTriggers() {
        var pace = SessionReplayPace()
        for i in 0..<24 { pace.spent(ms: 75, atMs: i * 2500) }
        #expect(pace.intervalMs(live: false) == 2500)
        #expect(pace.eventGapMs(live: false, nowMs: 60_000) == 300)
    }

    @Test("Past 5% of the main thread in the last minute, triggers fall back to the idle interval until the minute passes")
    func burstBudget() {
        var pace = SessionReplayPace()
        for i in 0..<64 { pace.spent(ms: 75, atMs: 1000 + i * 900) }
        #expect(pace.eventGapMs(live: false, nowMs: 58_700) == 2500)
        #expect(pace.eventGapMs(live: false, nowMs: 130_000) == 300)
    }

    @Test("Bytes over 600KB a minute stretch the interval; past twice that in a minute, triggers wait too")
    func bytes() {
        var pace = SessionReplayPace()
        for i in 0..<20 { pace.sent(bytes: 30_000, atMs: i * 1000) }
        #expect(pace.intervalMs(live: false) == 3000)
        #expect(pace.eventGapMs(live: false, nowMs: 20_000) == 300)
        for i in 20..<41 { pace.sent(bytes: 30_000, atMs: i * 1000) }
        #expect(pace.eventGapMs(live: false, nowMs: 41_000) == 3000)
        for i in 41..<61 { pace.sent(bytes: 0, atMs: i * 1000) }
        #expect(pace.intervalMs(live: false) == 2000)
    }

    @Test("Low Power Mode keeps recording; idle frames come every 8 seconds and taps still bring one soon")
    func lowPower() {
        var pace = SessionReplayPace()
        pace.lowPower = true
        #expect(pace.intervalMs(live: false) == 8000)
        #expect(pace.eventGapMs(live: false, nowMs: 0) == 300)
    }

    @Test("The interval stops at 8 seconds and reset forgets the past")
    func longest() {
        var pace = SessionReplayPace()
        for i in 0..<20 { pace.spent(ms: 2000, atMs: i * 8000) }
        #expect(pace.intervalMs(live: false) == 8000)
        pace.reset()
        #expect(pace.intervalMs(live: false) == 2000)
    }
}
