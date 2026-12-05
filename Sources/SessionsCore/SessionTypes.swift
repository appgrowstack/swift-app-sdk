import Foundation

public enum SessionValue: Sendable, Hashable, Codable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else { self = .string(try container.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

public enum SessionPlatform: String, Sendable, Codable, CaseIterable {
    case ios
    case android
}

public enum SessionEndReason: String, Sendable, Codable, CaseIterable {
    case backgroundTimeout = "background_timeout"
    case userClosed = "user_closed"
    case crashed
    case hung
    case killed
    case unknown
}

public enum SessionScreenVia: String, Sendable, Codable, CaseIterable {
    case launch, push, pop, tab, sheet, unknown
}

public enum SessionBackVia: String, Sendable, Codable, CaseIterable {
    case gesture, button, system
}

public enum SessionOrientation: String, Sendable, Codable, CaseIterable {
    case portrait, landscape
}

public enum SessionMarkKind: String, Sendable, Codable, CaseIterable {
    case campaignShown = "campaign_shown"
    case campaignEligible = "campaign_eligible"
    case paywallShown = "paywall_shown"
    case purchaseCompleted = "purchase_completed"
    case ticket
    case notifyOpened = "notify_opened"
    case onboardingStep = "onboarding_step"
}

public enum SessionReplayMode: String, Sendable, Codable {
    case record
    case buffer
}

public struct SessionSize: Sendable, Hashable, Codable {
    public var w: Double
    public var h: Double

    public init(w: Double, h: Double) {
        self.w = w
        self.h = h
    }

    public var orientation: SessionOrientation { w > h ? .landscape : .portrait }
}

public struct SessionRect: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    public var size: SessionSize { SessionSize(w: w, h: h) }
}
