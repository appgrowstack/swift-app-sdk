import Foundation

public struct ImpressionTracker: Sendable, Equatable {

    public enum Action: Sendable, Equatable {

        case startDwell(TimeInterval)

        case cancelDwell

        case none
    }

    public let threshold: Double

    public let dwell: TimeInterval

    private var isVisible = false
    private var isForeground = true

    public private(set) var hasFired = false

    public init(threshold: Double = 0.5, dwell: TimeInterval = 1.0) {
        self.threshold = threshold
        self.dwell = dwell
    }

    public mutating func visibility(_ fraction: Double) -> Action {
        visible(fraction >= threshold)
    }

    public mutating func visible(_ isVisible: Bool) -> Action {
        self.isVisible = isVisible
        return settle()
    }

    public mutating func foreground(_ active: Bool) -> Action {
        isForeground = active
        return settle()
    }

    public mutating func endEpisode() {
        isVisible = false
        hasFired = false
    }

    public mutating func dwellCompleted() -> Bool {
        guard isCountable, !hasFired else { return false }
        hasFired = true
        return true
    }

    private var isCountable: Bool { isVisible && isForeground }

    private mutating func settle() -> Action {
        guard isCountable else { return .cancelDwell }
        guard !hasFired else { return .none }
        return .startDwell(dwell)
    }
}
