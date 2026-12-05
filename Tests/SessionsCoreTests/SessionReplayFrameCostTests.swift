import Testing
@testable import SessionsCore

struct SessionReplayFrameCostTests {
    @Test("Frames under 16ms are normal")
    func fastFrames() {
        var cost = SessionReplayFrameCost()
        for _ in 0..<40 { cost.add(8) }
        #expect(cost.verdict == .normal)
    }

    @Test("Over 16ms at p95 is slow; under it again is normal")
    func slowFrames() {
        var cost = SessionReplayFrameCost()
        for _ in 0..<13 { cost.add(20) }
        #expect(cost.verdict == .slow)
        for _ in 0..<30 { cost.add(5) }
        #expect(cost.verdict == .normal)
    }

    @Test("Over 33ms at p95 is very slow and does not stop the recording")
    func verySlowFrames() {
        var cost = SessionReplayFrameCost()
        for _ in 0..<40 { cost.add(50) }
        #expect(cost.verdict == .verySlow)
        for _ in 0..<30 { cost.add(5) }
        #expect(cost.verdict == .normal)
    }

    @Test("Over 100ms at p95 stops the recording and stays stopped until reset")
    func degraded() {
        var cost = SessionReplayFrameCost()
        for _ in 0..<13 { cost.add(90) }
        #expect(cost.verdict == .verySlow)
        for _ in 0..<30 { cost.add(150) }
        #expect(cost.verdict == .degraded)
        for _ in 0..<40 { cost.add(1) }
        #expect(cost.verdict == .degraded)
        cost.reset()
        #expect(cost.verdict == .normal)
    }

    @Test("The first frames after launch are not counted")
    func warmUp() {
        var cost = SessionReplayFrameCost()
        for _ in 0..<3 { cost.add(3000) }
        for _ in 0..<10 { cost.add(6) }
        #expect(cost.verdict == .normal)
    }

    @Test("No stop threshold (the simulator) only spaces frames out")
    func neverStops() {
        var cost = SessionReplayFrameCost(stopP95Ms: nil)
        for _ in 0..<40 { cost.add(400) }
        #expect(cost.verdict == .verySlow)
    }

    @Test("Fewer than 10 counted frames decide nothing")
    func tooFew() {
        var cost = SessionReplayFrameCost()
        for _ in 0..<12 { cost.add(300) }
        #expect(cost.verdict == .normal)
        cost.add(300)
        #expect(cost.verdict == .degraded)
    }

    @Test("Percentiles of the counted frames")
    func percentiles() {
        var cost = SessionReplayFrameCost(warmUpFrames: 0)
        #expect(cost.percentiles == nil)
        for ms in 1...20 { cost.add(Double(ms)) }
        #expect(cost.percentiles?.p50 == 11)
        #expect(cost.percentiles?.p95 == 20)
    }
}
