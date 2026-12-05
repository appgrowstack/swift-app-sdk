import Foundation

package struct SessionGlassReuse: Sendable, Equatable {
    package static let maxAgeMs = 10_000

    private var areas: [SessionRect] = []
    private var takenAtMs: Int?

    package init() {}

    package func canReuse(_ areas: [SessionRect], nowMs: Int) -> Bool {
        guard let takenAtMs, !areas.isEmpty else { return false }
        return Self.rounded(areas) == self.areas && nowMs >= takenAtMs && nowMs - takenAtMs < Self.maxAgeMs
    }

    package mutating func taken(_ areas: [SessionRect], nowMs: Int) {
        self.areas = Self.rounded(areas)
        takenAtMs = nowMs
    }

    package mutating func clear() {
        areas = []
        takenAtMs = nil
    }

    private static func rounded(_ areas: [SessionRect]) -> [SessionRect] {
        areas.map { SessionRect(x: $0.x.rounded(), y: $0.y.rounded(), w: $0.w.rounded(), h: $0.h.rounded()) }
    }
}
