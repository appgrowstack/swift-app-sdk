import Foundation

extension SessionRules {
    package static func normalizeTap(x: Double, y: Double, window: SessionRect) -> NormalizedTap {
        let nx = fraction(x - window.x, of: window.w)
        let ny = fraction(y - window.y, of: window.h)
        let col = min(gridColumns - 1, nx * gridColumns / 10000)
        let row = min(gridRows - 1, ny * gridRows / 10000)
        return NormalizedTap(x: nx, y: ny, orientation: window.size.orientation, col: col, row: row,
                             cell: row * gridColumns + col)
    }

    static func fraction(_ value: Double, of whole: Double) -> Int {
        guard whole > 0 else { return 0 }
        let scaled = (value * 10000 / whole + 0.5).rounded(.down)
        return Int(min(10000, max(0, scaled)))
    }

    package static func rage(_ taps: [Tap], window: SessionSize) -> [Rage] {
        var detector = RageDetector(window: window)
        var found = taps.compactMap { detector.add($0) }
        if let last = detector.finish() { found.append(last) }
        return found
    }

    public struct TapMark: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            case target(String)
            case layer
        }

        public var kind: Kind
        public var frame: SessionRect
        public var layers: [String]

        public init(kind: Kind, frame: SessionRect, layers: [String] = []) {
            self.kind = kind
            self.frame = frame
            self.layers = layers
        }

        func contains(x: Double, y: Double) -> Bool {
            x >= frame.x && x < frame.x + frame.w && y >= frame.y && y < frame.y + frame.h
        }
    }

    package static func tapTarget(x: Double, y: Double, marks: [TapMark]) -> String? {
        let under = marks.filter { $0.contains(x: x, y: y) }
        var front: [String] = []
        for mark in under where mark.kind == .layer && mark.layers.count >= front.count {
            front = mark.layers
        }
        var best: (name: String, area: Double)?
        for mark in under where mark.layers == front {
            guard case .target(let name) = mark.kind else { continue }
            let area = mark.frame.w * mark.frame.h
            if area <= (best?.area ?? .greatestFiniteMagnitude) { best = (name, area) }
        }
        return best?.name
    }

    package static func isDead(capturing: Bool, tapAt t: Int, fingerprintBefore: String, after: [After]) -> Bool {
        guard capturing else { return false }
        let inWindow = after.filter { $0.t > t && $0.t <= t + deadWindowMs }
        if inWindow.contains(where: { $0.k == .screen || $0.k == .event }) { return false }
        let frames = inWindow.filter { $0.k == .frame }
        guard !frames.isEmpty else { return false }
        return frames.allSatisfy { $0.fingerprint == fingerprintBefore }
    }
}

public struct RageDetector: Sendable {
    public var window: SessionSize
    private var cluster: [SessionRules.Tap] = []

    public init(window: SessionSize) { self.window = window }

    public mutating func add(_ tap: SessionRules.Tap) -> SessionRules.Rage? {
        if let origin = cluster.first, tap.t - origin.t <= SessionRules.rageWindowMs,
           hypot(tap.x - origin.x, tap.y - origin.y) <= SessionRules.rageRadius {
            cluster.append(tap)
            return nil
        }
        let closed = finish()
        cluster = [tap]
        return closed
    }

    public mutating func expire(now: Int) -> SessionRules.Rage? {
        guard let origin = cluster.first, now - origin.t > SessionRules.rageWindowMs else { return nil }
        return finish()
    }

    public mutating func finish() -> SessionRules.Rage? {
        defer { cluster = [] }
        guard cluster.count >= SessionRules.rageMinTaps, let origin = cluster.first else { return nil }
        return SessionRules.Rage(t: cluster[2].t,
                                 x: SessionRules.fraction(origin.x, of: window.w),
                                 y: SessionRules.fraction(origin.y, of: window.h),
                                 count: cluster.count)
    }
}
