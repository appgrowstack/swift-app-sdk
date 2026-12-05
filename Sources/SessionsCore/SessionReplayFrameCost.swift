import Foundation

public struct SessionReplayFrameCost: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable {
        case normal
        case slow
        case verySlow
        case degraded
    }

    public var slowP95Ms: Double
    public var verySlowP95Ms: Double
    public var stopP95Ms: Double?
    public var warmUpFrames: Int
    public var window: Int
    public var minFrames: Int

    private var skipped = 0
    private var durations: [Double] = []
    public private(set) var verdict: Verdict = .normal

    public init(slowP95Ms: Double = 16, verySlowP95Ms: Double = 33, stopP95Ms: Double? = 100,
                warmUpFrames: Int = 3, window: Int = 30, minFrames: Int = 10) {
        self.slowP95Ms = slowP95Ms
        self.verySlowP95Ms = verySlowP95Ms
        self.stopP95Ms = stopP95Ms
        self.warmUpFrames = warmUpFrames
        self.window = window
        self.minFrames = minFrames
    }

    public func intervalMs(live: Bool) -> Int {
        if live { return 500 }
        switch verdict {
        case .normal: return 1000
        case .slow: return 2000
        case .verySlow, .degraded: return 5000
        }
    }

    @discardableResult
    public mutating func add(_ ms: Double) -> Verdict {
        guard verdict != .degraded else { return .degraded }
        guard ms.isFinite, ms >= 0 else { return verdict }
        if skipped < warmUpFrames {
            skipped += 1
            return verdict
        }
        durations.append(ms)
        if durations.count > window { durations.removeFirst(durations.count - window) }
        guard durations.count >= minFrames else { return verdict }
        let sorted = durations.sorted()
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        if let stop = stopP95Ms, p95 > stop {
            verdict = .degraded
        } else if p95 > verySlowP95Ms {
            verdict = .verySlow
        } else {
            verdict = p95 > slowP95Ms ? .slow : .normal
        }
        return verdict
    }

    public var percentiles: (p50: Double, p95: Double)? {
        guard !durations.isEmpty else { return nil }
        let sorted = durations.sorted()
        return (sorted[min(sorted.count - 1, sorted.count / 2)],
                sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))])
    }

    public mutating func reset() {
        skipped = 0
        durations = []
        verdict = .normal
    }
}
