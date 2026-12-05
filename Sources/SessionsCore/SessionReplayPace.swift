import Foundation

public struct SessionReplayPace: Sendable, Equatable {
    public static let idleMs = 2000
    public static let liveMs = 500
    public static let eventGapMs = 300
    public static let longestMs = 8000
    public static let budgetWindowMs = 60_000

    public var mainThreadShare: Double
    public var burstShare: Double
    public var bytesPerMinute: Int
    public var samples: Int
    public var lowPower = false

    private struct Spend: Sendable, Equatable {
        var atMs: Int
        var value: Double
    }

    private var costs: [Spend] = []
    private var sizes: [Spend] = []

    public init(mainThreadShare: Double = 0.03, burstShare: Double = 0.05, bytesPerMinute: Int = 600_000, samples: Int = 20) {
        self.mainThreadShare = mainThreadShare
        self.burstShare = burstShare
        self.bytesPerMinute = bytesPerMinute
        self.samples = samples
    }

    public mutating func spent(ms: Double, atMs: Int) {
        guard ms.isFinite, ms >= 0 else { return }
        Self.keep(&costs, Spend(atMs: atMs, value: ms), samples: samples)
    }

    public mutating func sent(bytes: Int, atMs: Int) {
        Self.keep(&sizes, Spend(atMs: atMs, value: Double(max(0, bytes))), samples: samples)
    }

    public func intervalMs(live: Bool) -> Int {
        if live { return Self.liveMs }
        if lowPower { return Self.longestMs }
        return Self.clamp(max(Double(Self.idleMs), medianCost / max(mainThreadShare, 0.001), meanBytes * 60_000 / Double(max(bytesPerMinute, 1))),
                          Self.idleMs, Self.longestMs)
    }

    public func eventGapMs(live: Bool, nowMs: Int) -> Int {
        if live { return Self.eventGapMs }
        let from = nowMs - Self.budgetWindowMs
        let costInWindow = costs.filter { $0.atMs > from }.reduce(0) { $0 + $1.value }
        let bytesInWindow = sizes.filter { $0.atMs > from }.reduce(0) { $0 + $1.value }
        let costFits = costInWindow + medianCost <= burstShare * Double(Self.budgetWindowMs)
        let bytesFit = bytesInWindow + meanBytes <= 2 * Double(bytesPerMinute) * Double(Self.budgetWindowMs) / 60_000
        return costFits && bytesFit ? Self.eventGapMs : intervalMs(live: false)
    }

    public mutating func reset() {
        costs = []
        sizes = []
    }

    private var medianCost: Double {
        let recent = costs.suffix(samples).map(\.value).sorted()
        return recent.isEmpty ? 0 : recent[recent.count / 2]
    }

    private var meanBytes: Double {
        let recent = sizes.suffix(samples).map(\.value)
        return recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count)
    }

    private static func keep(_ list: inout [Spend], _ spend: Spend, samples: Int) {
        list.append(spend)
        let from = spend.atMs - budgetWindowMs
        list.removeAll { $0.atMs <= from }
        if list.count > max(samples, 1) * 10 { list.removeFirst(list.count - max(samples, 1) * 10) }
    }

    private static func clamp(_ ms: Double, _ low: Int, _ high: Int) -> Int {
        let stepped = Int((ms / 100).rounded(.up)) * 100
        return min(high, max(low, stepped))
    }
}
