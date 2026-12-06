import AppEnvironment
import Foundation

public struct SessionDevice: Sendable, Equatable, Codable {
    public var sessionID: String
    public var startedAt: Int
    public var installID: String
    public var uid: String?
    public var platform: SessionPlatform
    public var appVersion: String
    public var build: String
    public var channel: String
    public var environment: String?
    public var environmentReason: String?
    public var lang: String
    public var region: String
    public var timeZone: String
    public var osVersion: String
    public var deviceModel: String
    public var screen: Screen
    public var sdkVersion: String

    public struct Screen: Sendable, Equatable, Codable {
        public var w: Double
        public var h: Double
        public var scale: Double

        public init(w: Double, h: Double, scale: Double) {
            self.w = w
            self.h = h
            self.scale = scale
        }
    }

    public init(sessionID: String, startedAt: Int, info: SessionDeviceInfo, installID: String) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.installID = installID
        self.uid = info.uid
        self.platform = info.platform
        self.appVersion = info.appVersion
        self.build = info.build
        self.channel = info.environment.channel
        self.environment = info.environment.value.rawValue
        self.environmentReason = info.environment.reason.rawValue
        self.lang = info.lang
        self.region = info.region
        self.timeZone = info.timeZone
        self.osVersion = info.osVersion
        self.deviceModel = info.deviceModel
        self.screen = info.screen
        self.sdkVersion = info.sdkVersion
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case startedAt = "started_at"
        case installID = "install_id"
        case uid, platform
        case appVersion = "app_version"
        case build, channel, environment
        case environmentReason = "environment_reason"
        case lang, region
        case timeZone = "time_zone"
        case osVersion = "os_version"
        case deviceModel = "device_model"
        case screen
        case sdkVersion = "sdk_version"
    }
}

public struct SessionDeviceInfo: Sendable, Equatable {
    public var installID: String?
    public var uid: String?
    public var platform: SessionPlatform
    public var appVersion: String
    public var build: String
    public var environment: AppEnvironment
    public var lang: String
    public var region: String
    public var timeZone: String
    public var osVersion: String
    public var deviceModel: String
    public var screen: SessionDevice.Screen
    public var sdkVersion: String

    public init(installID: String? = nil, uid: String? = nil, platform: SessionPlatform = .ios, appVersion: String,
                build: String, environment: AppEnvironment, lang: String, region: String, timeZone: String, osVersion: String,
                deviceModel: String, screen: SessionDevice.Screen, sdkVersion: String = SessionsSDK.version) {
        self.installID = installID
        self.uid = uid
        self.platform = platform
        self.appVersion = appVersion
        self.build = build
        self.environment = environment
        self.lang = lang
        self.region = region
        self.timeZone = timeZone
        self.osVersion = osVersion
        self.deviceModel = deviceModel
        self.screen = screen
        self.sdkVersion = sdkVersion
    }
}

public struct SessionBatch: Sendable, Equatable, Codable {
    public var session: SessionDevice
    public var seq: Int
    public var events: [SessionEvent]

    public init(session: SessionDevice, seq: Int, events: [SessionEvent]) {
        self.session = session
        self.seq = seq
        self.events = events
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public enum SessionSinkReply: Sendable, Equatable {
    case accepted(replay: SessionReplayMode? = nil, keepProps: [String: [String]]? = nil,
                  uploadToken: String? = nil, live: SessionLiveOffer? = nil)
    case disabled
}

public protocol SessionSink: Sendable {
    func send(_ batch: SessionBatch) async throws -> SessionSinkReply
}


public struct SessionLiveOffer: Sendable, Equatable, Codable {
    public var token: String
    public var url: URL

    public init(token: String, url: URL) {
        self.token = token
        self.url = url
    }

    public var untilMs: Int? {
        token.split(separator: ".").first.flatMap { Int($0) }.map { $0 * 1000 }
    }
}
