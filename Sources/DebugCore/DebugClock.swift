import Foundation

public enum DebugClockChange: Sendable, Hashable {
    case add(seconds: Int)
    case set(at: Date)
    case reset
}

public struct DebugClockAnswer: Sendable, Hashable {
    public let offset: Int
    public let now: Date
    public let eventTime: Date
    public let clockOffset: Int?
}

public enum DebugClockRules {
    public static let steps = [3600, 86_400, 604_800, 2_592_000]

    public static func apply(_ changes: [DebugClockChange], to offset: Int, deviceNow: Date) -> Int {
        changes.reduce(offset) { current, change in
            switch change {
            case .add(let seconds): current + seconds
            case .set(let at): (milliseconds(at) - milliseconds(deviceNow)) / 1000
            case .reset: 0
            }
        }
    }

    public static func answer(deviceNow: Date, offset: Int, readsOverrides: Bool) -> DebugClockAnswer {
        let applied = readsOverrides ? offset : 0
        return DebugClockAnswer(offset: offset, now: deviceNow.addingTimeInterval(TimeInterval(applied)), eventTime: deviceNow,
                                clockOffset: applied == 0 ? nil : applied)
    }

    static func milliseconds(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000).rounded())
    }
}
