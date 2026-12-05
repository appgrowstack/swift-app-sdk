import Foundation

package enum SessionThermalLevel: Sendable, Equatable {
    case nominal
    case fair
    case serious
    case critical
}

package struct SessionFrameSize: Sendable, Equatable {
    package var scale: Double
    package var w: Int
    package var h: Int
}

extension SessionRules {
    package static func replayPause(thermal: SessionThermalLevel, batteryUnplugged: Bool,
                                    batteryLevel: Double) -> SessionReplayRecorder.StopReason? {
        if thermal == .serious || thermal == .critical { return .thermal }
        if batteryUnplugged, batteryLevel >= 0, batteryLevel < 0.2 { return .battery }
        return nil
    }

    package static func replayNetwork(satisfied: Bool, expensive: Bool, constrained: Bool) -> SessionReplayRecorder.Network {
        guard satisfied else { return .offline }
        return expensive || constrained ? .metered : .unmetered
    }

    public static let frameWidth = 390.0

    package static func frameSize(width: Double, height: Double, maxWidth: Double = frameWidth) -> SessionFrameSize? {
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, maxWidth / width)
        return SessionFrameSize(scale: scale,
                                w: max(1, Int((width * scale).rounded())),
                                h: max(1, Int((height * scale).rounded())))
    }

    package static func isPasswordField(secureEntry: Bool, passwordContent: Bool) -> Bool {
        secureEntry || passwordContent
    }

    package static let fingerprintSize = (w: 16, h: 32)

    package static func fingerprint(gray: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        return String(gray.map { digits[Int($0 >> 4)] })
    }
}

package struct SessionReplaySchedule: Sendable, Equatable {
    package static let afterScreenMs = 300
    package static let afterTapMs = 500
    package static let afterScrollMs = 200
    package static let afterForegroundMs = 300
    package static let longestTransitionWaitMs = 1000

    package private(set) var lastCaptureAt = 0
    package private(set) var dueAt = 0
    package private(set) var lastScreen: String?
    package private(set) var wasScrolling = false
    package private(set) var touches = 0
    package private(set) var session: String?

    package init() {}

    package mutating func touch(down: Bool) {
        touches = max(0, touches + (down ? 1 : -1))
    }

    package mutating func tapped(nowMs: Int) {
        touches = 0
        dueSoon(nowMs + Self.afterTapMs)
    }

    package mutating func enteredForeground(nowMs: Int) {
        touches = 0
        wasScrolling = false
        dueSoon(nowMs + Self.afterForegroundMs)
    }

    package mutating func sessionChanged(to id: String?) -> Bool {
        guard id != session else { return false }
        session = id
        return true
    }

    @discardableResult
    package mutating func screen(_ screen: String?, nowMs: Int) -> Bool {
        guard screen != lastScreen else { return false }
        lastScreen = screen
        dueSoon(nowMs + Self.afterScreenMs)
        return true
    }

    package mutating func nothingWanted() {
        wasScrolling = false
    }

    package mutating func shouldTake(nowMs: Int, scrolling: Bool, transitioning: Bool, encoding: Bool, intervalMs: Int, eventGapMs: Int) -> Bool {
        if wasScrolling, !scrolling { dueSoon(nowMs + Self.afterScrollMs) }
        wasScrolling = scrolling
        guard !encoding, touches == 0, !scrolling else { return false }
        if transitioning, dueAt != 0, nowMs < dueAt + Self.longestTransitionWaitMs { return false }
        let since = nowMs - lastCaptureAt
        let triggered = dueAt != 0 && nowMs >= dueAt && since >= eventGapMs
        guard triggered || since >= intervalMs else { return false }
        dueAt = 0
        lastCaptureAt = nowMs
        return true
    }

    private mutating func dueSoon(_ at: Int) {
        if dueAt == 0 || at < dueAt { dueAt = at }
    }
}
