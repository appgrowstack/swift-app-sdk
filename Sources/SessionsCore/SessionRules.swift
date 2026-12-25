import Foundation

public enum SessionRules {
    package static let backgroundTimeoutMs = 1_800_000
    package static let rageWindowMs = 1000
    package static let rageRadius: Double = 30
    package static let rageMinTaps = 3
    package static let deadWindowMs = 1500
    package static let quickBackMs = 2000
    package static let maxPropLength = 48
    package static let gridColumns = 40
    package static let gridRows = 80

    public enum LifecycleStep: String, Sendable, Codable {
        case launch, background, foreground
    }

    public struct SplitSession: Sendable, Equatable {
        public enum By: String, Sendable, Equatable {
            case backgroundTimeout = "background_timeout"
            case launch
        }

        public var start: Int
        public var end: Int?
        public var by: By?
    }

    public struct Split: Sendable, Equatable {
        public var sessionOfStep: [Int]
        public var sessions: [SplitSession]
    }

    public struct NormalizedTap: Sendable, Equatable {
        public var x: Int
        public var y: Int
        public var orientation: SessionOrientation
        public var col: Int
        public var row: Int
        public var cell: Int
    }

    public struct Tap: Sendable, Equatable {
        public var t: Int
        public var x: Double
        public var y: Double

        public init(t: Int, x: Double, y: Double) {
            self.t = t
            self.x = x
            self.y = y
        }
    }

    public struct Rage: Sendable, Equatable {
        public var t: Int
        public var x: Int
        public var y: Int
        public var count: Int
    }

    public struct After: Sendable, Equatable {
        public enum Kind: String, Sendable {
            case screen, event, frame
        }

        public var t: Int
        public var k: Kind
        public var fingerprint: String?

        public init(t: Int, k: Kind, fingerprint: String? = nil) {
            self.t = t
            self.k = k
            self.fingerprint = fingerprint
        }
    }

    public enum NavigationOp: String, Sendable, Codable {
        case launch, push, tab, sheet, pop, dismiss
    }

    public struct NavigationStep: Sendable, Equatable {
        public var t: Int
        public var op: NavigationOp
        public var screen: String
        public var by: SessionBackVia?

        public init(t: Int, op: NavigationOp, screen: String, by: SessionBackVia? = nil) {
            self.t = t
            self.op = op
            self.screen = screen
            self.by = by
        }
    }

    public enum NavigationEvent: Sendable, Equatable {
        case screen(t: Int, screen: String, via: SessionScreenVia)
        case back(t: Int, screen: String, via: SessionBackVia)
        case quickBack(t: Int, screen: String, ms: Int)
    }

    public struct EndInput: Sendable, Equatable {
        public var platform: SessionPlatform
        public var androidAPI: Int?
        public var previousRecord: Bool
        public var runningFlag: Bool
        public var lastEvent: String?
        public var metricKitCrash: Bool
        public var lateMetricKitCrash: Bool
        public var exitReason: String?
        public var crashHandler: Bool

        public init(platform: SessionPlatform, androidAPI: Int? = nil, previousRecord: Bool, runningFlag: Bool,
                    lastEvent: String? = nil, metricKitCrash: Bool = false, lateMetricKitCrash: Bool = false,
                    exitReason: String? = nil, crashHandler: Bool = false) {
            self.platform = platform
            self.androidAPI = androidAPI
            self.previousRecord = previousRecord
            self.runningFlag = runningFlag
            self.lastEvent = lastEvent
            self.metricKitCrash = metricKitCrash
            self.lateMetricKitCrash = lateMetricKitCrash
            self.exitReason = exitReason
            self.crashHandler = crashHandler
        }
    }

    public struct EndDecision: Sendable, Equatable {
        public var reason: SessionEndReason
        public var revised: SessionEndReason?
    }

    public struct ScrollSample: Sendable, Equatable {
        public var offsetY: Double
        public var height: Double
        public var contentHeight: Double
        public var row: Int?

        public init(offsetY: Double, height: Double, contentHeight: Double, row: Int? = nil) {
            self.offsetY = offsetY
            self.height = height
            self.contentHeight = contentHeight
            self.row = row
        }

        public var ratio: Int {
            guard contentHeight > height else { return 10000 }
            let value = ((offsetY + height) * 10000 / contentHeight).rounded(.down)
            return Int(min(10000, max(0, value)))
        }
    }

    public struct ScrollDepth: Sendable, Equatable {
        public var maxRatio: Int
        public var maxRow: Int?
    }

    public enum EventSource: String, Sendable {
        case common
        case app
    }

    package static let commonCatalog: Set<String> = [
        "first_open", "internal_device", "session_started", "screen_viewed", "tapped", "onboarding_step",
        "onboarding_completed", "signed_in", "experiment_assigned", "paywall_shown", "paywall_loaded",
        "paywall_scrolled", "paywall_plan_selected", "paywall_purchase_tapped", "paywall_purchase_result",
        "paywall_backgrounded", "paywall_closed", "purchase_completed", "restore_completed", "review_requested",
        "notice_shown", "notice_opened", "notice_link_tapped", "experiment_exposed", "config_rejected", "campaign_eligible",
        "campaign_skipped", "campaign_rejected", "campaigns_stale", "campaigns_loaded", "campaign_shown",
        "campaign_presented", "campaign_tapped", "campaign_dismissed", "campaign_action_completed", "screen_shown",
        "screen_action", "screen_closed", "screen_failed", "paywall_declined", "paywall_purchase_abandoned",
        "paywall_purchase_failed", "sdk_start", "sdk_misconfigured", "media_failed", "app_updated", "link_opened",
        "link_paste_offered", "link_paste_tapped", "paywall_step_shown", "paywall_gate_resolved", "purchase_restored", "purchase_rejected", "entitlement_changed",
        "offer_window_started", "debug_menu_opened", "debug_override_changed", "debug_reset", "debug_scenario_applied",
        "action_result", "startup_stage"
    ]

    public struct KeptProps: Sendable, Equatable {
        public var props: [String: SessionValue]
        public var propsDropped: Bool
    }

    public enum Feature: String, Sendable {
        case on, off, paused
    }

    public enum PriorityReason: String, Sendable, CaseIterable, Comparable {
        case rage, dead, hang, ticket
        case campaignQuickEnd = "campaign_quick_end"
        case paywallNoPurchase = "paywall_no_purchase"
        case onboardingUnfinished = "onboarding_unfinished"

        public static func < (lhs: Self, rhs: Self) -> Bool {
            allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
        }
    }

    public enum Upload: String, Sendable {
        case none, all, buffered
    }

    public enum SessionReplayState: String, Sendable {
        case none, buffer, record, priority
    }

    public struct SamplingInput: Sendable {
        public var project: String
        public var sessionID: String
        public var feature: Feature
        public var replayEnabled: Bool
        public var sample: Double
        public var dailyCap: Int
        public var internalDevice: Bool
        public var recordedToday: Int
        public var events: [SessionEvent]

        public init(project: String, sessionID: String, feature: Feature, replayEnabled: Bool, sample: Double,
                    dailyCap: Int, internalDevice: Bool, recordedToday: Int, events: [SessionEvent]) {
            self.project = project
            self.sessionID = sessionID
            self.feature = feature
            self.replayEnabled = replayEnabled
            self.sample = sample
            self.dailyCap = dailyCap
            self.internalDevice = internalDevice
            self.recordedToday = recordedToday
            self.events = events
        }
    }

    public struct Sampling: Sendable, Equatable {
        public var accept: Bool
        public var answer: SessionReplayMode?
        public var capture: Bool
        public var hash: UInt32?
        public var upload: Upload
        public var uploadFromT: Int?
        public var priority: [PriorityReason]
        public var previousSessionUpload: Bool
        public var sessionReplay: SessionReplayState?
    }
}
