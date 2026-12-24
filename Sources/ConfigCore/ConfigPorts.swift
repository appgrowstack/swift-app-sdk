import Foundation
import RulesCore

public enum ConfigFetchResult: Sendable, Equatable {
    case notModified
    case fetched(Data, etag: String?)
    case bundled(Data, etag: String?)
}

public protocol ConfigSetSource: Sendable {
    var signingKeys: [SigningKey] { get }
    func fetch(etag: String?) async throws -> ConfigFetchResult
}

public struct ConfigSetFetchFailure: Error, Equatable {
    public let status: Int
    public init(status: Int) { self.status = status }
}

public struct BundledConfigSetSource: ConfigSetSource {
    public struct Missing: Error, Equatable {
        public let resource: String
    }

    public let data: Data?
    public let signingKeys: [SigningKey] = []
    private let resource: String

    public init(resource: String, bundle: Bundle = .main) {
        self.resource = resource
        data = bundle.url(forResource: resource, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    public static func bundled(_ resource: String) -> BundledConfigSetSource {
        BundledConfigSetSource(resource: resource)
    }

    public init(data: Data) {
        resource = "data"
        self.data = data
    }

    public var etag: String { "\"bundled-\(data.map(BundledConfigSetSource.fnv64) ?? "none")\"" }

    static func fnv64(_ bytes: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    public func fetch(etag: String?) async throws -> ConfigFetchResult {
        guard let data else { throw Missing(resource: resource) }
        return etag == self.etag ? .notModified : .bundled(data, etag: self.etag)
    }
}


public protocol ConfigStorage: Sendable {
    var setData: Data? { get nonmutating set }
    var etag: String? { get nonmutating set }
}

public struct UserDefaultsConfigStorage: ConfigStorage, @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String

    public init(defaults: UserDefaults = .standard, prefix: String = "app_config.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    public var setData: Data? {
        get { defaults.data(forKey: prefix + "set") }
        nonmutating set { defaults.set(newValue, forKey: prefix + "set") }
    }

    public var etag: String? {
        get { defaults.string(forKey: prefix + "etag") }
        nonmutating set { defaults.set(newValue, forKey: prefix + "etag") }
    }
}

public struct ConfigContext: Sendable, Hashable {
    public var platform: String
    public var appVersion: String
    public var build: String
    public var channel: String
    public var lang: String
    public var region: String?
    public var firstSeenAt: Date
    public var timeZone: TimeZone

    public init(platform: String = "ios", appVersion: String, build: String, channel: String, lang: String, region: String? = nil,
                firstSeenAt: Date, timeZone: TimeZone = .current) {
        self.platform = platform
        self.appVersion = appVersion
        self.build = build
        self.channel = channel
        self.lang = lang
        self.region = region
        self.firstSeenAt = firstSeenAt
        self.timeZone = timeZone
    }

    public func facts(now: Date) -> [String: JSONValue] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: firstSeenAt), to: calendar.startOfDay(for: now)).day ?? 0
        var facts: [String: JSONValue] = [
            "platform": .string(platform), "app_version": .string(appVersion), "build": .string(build),
            "channel": .string(channel), "lang": .string(lang), "days_since_first_seen": .int(max(0, days))
        ]
        if let region { facts["region"] = .string(region) }
        return facts
    }
}
