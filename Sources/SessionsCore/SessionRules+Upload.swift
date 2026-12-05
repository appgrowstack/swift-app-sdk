import Foundation

extension SessionRules {
    public enum ReplayUploadStep: Sendable, Equatable {
        case send
        case skipSession
        case stop
    }

    public enum ReplayUploadAnswer: Sendable, Equatable {
        case stored
        case dropSegment
        case dropSession
        case retryLater
    }

    public static func replayUploadStep(mode: SessionReplayMode, priority: Bool, hasToken: Bool,
                                        network: SessionReplayRecorder.Network,
                                        meteredUsedToday: Int, segmentBytes: Int, meteredDailyBytes: Int) -> ReplayUploadStep {
        if network == .offline { return .stop }
        guard hasToken, mode == .record || priority else { return .skipSession }
        if network == .metered, meteredUsedToday + segmentBytes > meteredDailyBytes { return .stop }
        return .send
    }

    public static func replayUploadAnswer(status: Int) -> ReplayUploadAnswer {
        switch status {
        case 200 ..< 300: .stored
        case 403, 404: .dropSession
        case 401, 408, 429: .retryLater
        case 400 ..< 500: .dropSegment
        default: .retryLater
        }
    }
}
