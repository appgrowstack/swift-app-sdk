import CryptoKit
import Foundation
import Security

public final class AppGrowStack: Sendable {
    public let publicKey: String
    public let environment: AppGrowStackEnvironment
    public let installID: String
    public let app: AppGrowStackApp
    public let firstSeenAt: Date
    public let activity: AppGrowStackActivity
    public let isInternalDevice: @Sendable () -> Bool
    public let deviceHash: String
    let http: any AppGrowStackHTTP
    let segmentStore: any AppGrowStackSegmentStore
    let clock: @Sendable () -> Date
    public let placementBox = AppGrowStackPlacementBox()
    public let startMs: Int

    public init(
        publicKey: String,
        environment: AppGrowStackEnvironment = .production,
        installID: String,
        firstSeenAt: Date? = nil,
        app: AppGrowStackApp,
        isInternalDevice: @escaping @Sendable () -> Bool = { false },
        storage: any AppGrowStackStorage = UserDefaultsAppGrowStackStorage(),
        deviceStore: any AppGrowStackDeviceStore = KeychainAppGrowStackDeviceStore(),
        http: any AppGrowStackHTTP = URLSessionAppGrowStackHTTP(),
        segmentStore: any AppGrowStackSegmentStore = UserDefaultsAppGrowStackSegmentStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let started = ContinuousClock.now
        self.segmentStore = segmentStore
        self.clock = now
        self.publicKey = publicKey
        self.environment = environment
        self.installID = installID.lowercased()
        self.app = app
        self.isInternalDevice = isInternalDevice
        self.http = http
        self.activity = AppGrowStackActivity()
        self.deviceHash = Self.deviceHash(publicKey: publicKey, deviceID: deviceStore.deviceID())
        let stored = storage.firstSeenAt
        let earliest = [stored, firstSeenAt, stored == nil && firstSeenAt == nil ? now() : nil].compactMap { $0 }.min()!
        if stored != earliest { storage.firstSeenAt = earliest }
        self.firstSeenAt = earliest
        let elapsed = ContinuousClock.now - started
        startMs = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    public var person: @Sendable () -> String {
        let id = installID
        return { id }
    }

    public static func deviceHash(publicKey: String, deviceID: String) -> String {
        SHA256.hash(data: Data("\(publicKey):\(deviceID)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func clientHeader(sdk: String, version: String) -> String {
        "\(app.platform)/\(app.version)/\(sdk)/\(version)"
    }

    public func request(_ method: String, _ path: String, query: [URLQueryItem] = [], sdk: String, version: String) -> URLRequest {
        var components = URLComponents(url: environment.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(publicKey)", forHTTPHeaderField: "Authorization")
        request.setValue(clientHeader(sdk: sdk, version: version), forHTTPHeaderField: "AppGrowStack-Client")
        request.setValue(deviceHash, forHTTPHeaderField: "AppGrowStack-Device")
        request.setValue(installID, forHTTPHeaderField: "AppGrowStack-Install")
        return request
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await http.send(request)
    }
}

public enum AppGrowStackEnvironment: Sendable, Hashable {
    case production
    case staging
    case local(URL)

    public var baseURL: URL {
        switch self {
        case .production: URL(string: "https://api.appgrowstack.com")!
        case .staging: URL(string: "https://api-staging.appgrowstack.com")!
        case .local(let url): url
        }
    }
}

public struct AppGrowStackApp: Sendable, Hashable {
    public enum Channel: String, Sendable, Hashable {
        case appStore = "appstore"
        case testFlight = "testflight"
        case debug
    }

    public var platform: String
    public var version: String
    public var build: String
    public var channel: Channel
    public var lang: String
    public var region: String?

    public init(platform: String = "ios", version: String, build: String, channel: Channel, lang: String, region: String? = nil) {
        self.platform = platform
        self.version = version
        self.build = build
        self.channel = channel
        self.lang = lang
        self.region = region
    }

    public static func current(channel: Channel, bundle: Bundle = .main, locale: Locale = .current) -> AppGrowStackApp {
        let info = bundle.infoDictionary ?? [:]
        return AppGrowStackApp(
            version: normalizedVersion(info["CFBundleShortVersionString"] as? String ?? "0.0"),
            build: String((info["CFBundleVersion"] as? String ?? "0").prefix(32)),
            channel: channel,
            lang: bundle.preferredLocalizations.first ?? locale.language.languageCode?.identifier ?? "en",
            region: locale.region?.identifier
        )
    }

    static func normalizedVersion(_ raw: String) -> String {
        let parts = raw.split(separator: ".").prefix(3)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return "0.0" }
        return parts.joined(separator: ".")
    }
}

public protocol AppGrowStackStorage: Sendable {
    var firstSeenAt: Date? { get nonmutating set }
}

public struct UserDefaultsAppGrowStackStorage: AppGrowStackStorage, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var firstSeenAt: Date? {
        get { (defaults.object(forKey: "appgrowstack.first_seen_at") as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } }
        nonmutating set { defaults.set(newValue.map { NSNumber(value: $0.timeIntervalSince1970) }, forKey: "appgrowstack.first_seen_at") }
    }
}

public final class MemoryAppGrowStackStorage: AppGrowStackStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Date?

    public init(firstSeenAt: Date? = nil) { stored = firstSeenAt }

    public var firstSeenAt: Date? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

public protocol AppGrowStackDeviceStore: Sendable {
    func deviceID() -> String
}

public struct KeychainAppGrowStackDeviceStore: AppGrowStackDeviceStore, @unchecked Sendable {
    public static let service = "com.appgrowstack.device"
    public static let account = "device_id"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func deviceID() -> String {
        if let stored = read() { return stored }
        let made = UUID().uuidString.lowercased()
        if write(made), let stored = read() { return stored }
        if let fallback = defaults.string(forKey: "appgrowstack.device_id") { return fallback }
        defaults.set(made, forKey: "appgrowstack.device_id")
        return made
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    private func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let id = String(data: data, encoding: .utf8), !id.isEmpty else { return nil }
        return id
    }

    private func write(_ id: String) -> Bool {
        var q = query
        q[kSecValueData as String] = Data(id.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

public final class MemoryAppGrowStackDeviceStore: AppGrowStackDeviceStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    public init(deviceID: String? = nil) { stored = deviceID }

    public func deviceID() -> String {
        lock.withLock {
            if let stored { return stored }
            let made = UUID().uuidString.lowercased()
            stored = made
            return made
        }
    }
}

public protocol AppGrowStackHTTP: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionAppGrowStackHTTP: AppGrowStackHTTP {
    public let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
