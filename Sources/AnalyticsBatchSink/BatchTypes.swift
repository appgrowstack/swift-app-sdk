import AnalyticsCore
import AppEnvironment
import Foundation
import RulesCore

public struct EnvelopeContext: Sendable, Equatable {

    public var installID: String
    public var appVersion: String
    public var build: String
    public var environment: AppEnvironment
    public var lang: String
    public var region: String

    public init(installID: String, appVersion: String, build: String, environment: AppEnvironment, lang: String, region: String) {
        self.installID = installID
        self.appVersion = appVersion
        self.build = build
        self.environment = environment
        self.lang = lang
        self.region = region
    }

    public static func current(
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main,
        environment: AppEnvironment = .current,
        locale: Locale = .current
    ) -> EnvelopeContext {
        let info = bundle.infoDictionary ?? [:]
        return EnvelopeContext(
            installID: InstallID.current(defaults: defaults),
            appVersion: info["CFBundleShortVersionString"] as? String ?? "",
            build: info["CFBundleVersion"] as? String ?? "",
            environment: environment,
            lang: languageTag(of: locale),
            region: locale.region?.identifier ?? ""
        )
    }
}

extension EnvelopeContext {

    public static func languageTag(of locale: Locale) -> String {
        guard let code = locale.language.languageCode?.identifier else { return "" }
        guard let script = locale.language.script?.identifier else { return code }
        let usual = Locale.Language(identifier: code).script?.identifier
        guard code == "zh" || script != usual else { return code }
        return "\(code)-\(script)"
    }
}

public struct BatchTransport: Sendable {

    let perform: @Sendable (URLRequest) async throws -> HTTPURLResponse

    public init(_ perform: @escaping @Sendable (URLRequest) async throws -> HTTPURLResponse) {
        self.perform = perform
    }

    public static let urlSession = BatchTransport { request in
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return http
    }
}

enum BatchOutcome: Sendable, Equatable {
    case delivered
    case rejected
    case retryLater(after: Duration?)

    init(status: Int, retryAfter: String?) {
        switch status {
        case 200..<300:
            self = .delivered
        case 401, 403, 408, 429, 500..<600:
            self = .retryLater(after: retryAfter.flatMap(Int.init).map { .seconds(max(0, $0)) })
        default:
            self = .rejected
        }
    }
}

public struct BatchPolicy: Sendable, Equatable {

    public var maxEvents: Int

    public var maxBytes: Int

    public var capacity: Int

    public var flushThreshold: Int

    public var minimumInterval: Duration

    public init(
        maxEvents: Int = 100,
        maxBytes: Int = 65_536,
        capacity: Int = 500,
        flushThreshold: Int = 100,
        minimumInterval: Duration = .seconds(60)
    ) {
        self.maxEvents = maxEvents
        self.maxBytes = maxBytes
        self.capacity = capacity
        self.flushThreshold = flushThreshold
        self.minimumInterval = minimumInterval
    }

    public static let standard = BatchPolicy()
}

public struct FlushReport: Sendable, Equatable {

    public enum Status: Sendable, Equatable {
        case emptied
        case throttled(until: Date)
        case busy
        case deferred(until: Date)
    }

    public let status: Status

    public let delivered: Int

    public let discarded: Int

    public let remaining: Int
}

public struct EnvelopeDebug: Sendable, Hashable, Codable {
    public var kinds: [String]
    public var clockOffsetSeconds: Int?

    public init(kinds: [String], clockOffsetSeconds: Int?) {
        self.kinds = kinds
        self.clockOffsetSeconds = clockOffsetSeconds
    }

    var wire: JSONValue {
        .object([
            "overrides": .array(kinds.map(JSONValue.string)),
            "clock_offset_s": clockOffsetSeconds.map(JSONValue.int) ?? .null,
        ])
    }
}
