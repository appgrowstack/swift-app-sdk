import AppEnvironment
import CryptoKit
import Foundation
import os
import RulesCore
import Security

public final class AppGrowStack: Sendable {
    public let publicKey: String
    public let server: AppGrowStackServer
    public let signingKeys: [SigningKey]
    public let installID: String
    public let app: AppGrowStackApp
    public let firstSeenAt: Date
    public let activity: AppGrowStackActivity
    public let isInternalDevice: @Sendable () -> Bool
    public let deviceHash: String
    let http: any AppGrowStackHTTP
    public let assignment: @Sendable () async -> AppGrowStackAssignment?
    public let storefront: @Sendable () async -> String?
    let meState: AppGrowStackMeState
    public let clock: AppGrowStackClock
    let storage: any AppGrowStackStorage
    let adopted: AppGrowStackAdoptedPerson
    let previewBox = AppGrowStackPreviewBox()
    public let startMs: Int

    public init(
        publicKey: String,
        signingKeys: [SigningKey],
        server: AppGrowStackServer = .production,
        installID: String,
        assignment: @escaping @Sendable () async -> AppGrowStackAssignment?,
        storefront: @escaping @Sendable () async -> String? = { await AppGrowStackStorefront.current() },
        firstSeenAt: Date? = AppGrowStack.installedAt(),
        app: AppGrowStackApp,
        isInternalDevice: @escaping @Sendable () -> Bool = { false },
        storage: any AppGrowStackStorage = UserDefaultsAppGrowStackStorage(),
        deviceStore: any AppGrowStackDeviceStore = KeychainAppGrowStackDeviceStore(),
        http: any AppGrowStackHTTP = URLSessionAppGrowStackHTTP(),
        meStore: any AppGrowStackMeStore = UserDefaultsAppGrowStackMeStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let started = ContinuousClock.now
        if Self.misconfiguration(server: server, signingKeys: signingKeys) != nil {
            assertionFailure("AppGrowStack: signingKeys is empty on the production server, so a changed set would not be noticed")
        }
        self.assignment = assignment
        self.storefront = storefront
        self.meState = AppGrowStackMeState(store: meStore)
        self.storage = storage
        self.adopted = AppGrowStackAdoptedPerson(storage.personID)
        self.clock = AppGrowStackClock(device: now)
        self.publicKey = publicKey
        self.server = server
        self.signingKeys = Array(signingKeys.prefix(SetSignature.maxKeys))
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

    public var misconfiguration: AppGrowStackMisconfiguration? {
        Self.misconfiguration(server: server, signingKeys: signingKeys)
    }

    static func misconfiguration(server: AppGrowStackServer, signingKeys: [SigningKey]) -> AppGrowStackMisconfiguration? {
        server == .production && signingKeys.isEmpty ? .signingKeysMissing : nil
    }

    public static let publicKeyInfoKey = "APPGROWSTACK_PUBLIC_KEY"

    public static func publicKey(bundle: Bundle = .main) -> String? {
        publicKey(raw: bundle.object(forInfoDictionaryKey: publicKeyInfoKey) as? String)
    }

    static func publicKey(raw: String?) -> String? {
        let key = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return key.hasPrefix("pk_") ? key : nil
    }

    public static func installedAt(fileManager: FileManager = .default) -> Date? {
        guard let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        return (try? fileManager.attributesOfItem(atPath: library.path))?[.creationDate] as? Date
    }

    public var person: @Sendable () -> String {
        let id = installID
        let adopted = adopted
        return { adopted.value ?? id }
    }

    public var adoptedPerson: String? { adopted.value }

    public func adopt(_ identity: AppGrowStackIdentity) {
        guard let id = AppGrowStackIdentity.validPersonID(identity.personID) else { return }
        storage.personID = id
        adopted.become(id, mergedFrom: identity.mergedFrom.flatMap(AppGrowStackIdentity.validPersonID))
    }

    public func forgetPerson() {
        storage.personID = AppGrowStackAdoptedPerson.signedOut
        adopted.become(AppGrowStackAdoptedPerson.signedOut)
    }

    package static let personHeaderName = "AppGrowStack-Person"

    package var personHeader: String? { adopted.header }

    package func findMergedPeople(from: Set<String>) async -> Set<String> {
        guard let asking = adopted.mergesToAsk(from) else { return [] }
        let people = asking.from.sorted()
        for start in stride(from: 0, to: people.count, by: Self.mergesPerRequest) {
            let batch = Array(people[start..<min(start + Self.mergesPerRequest, people.count)])
            guard let merged = await askMerged(into: asking.into, from: batch) else { break }
            adopted.settle(asking, from: batch, merged: merged)
        }
        return adopted.merged(from)
    }

    private static let mergesPerRequest = 20

    private struct MergesQuestion: Encodable {
        let into: String
        let from: [String]

        enum CodingKeys: String, CodingKey {
            case into = "person_id"
            case from
        }
    }

    private struct MergesAnswer: Decodable {
        let mergedFrom: Set<String>

        enum CodingKeys: String, CodingKey { case mergedFrom = "merged_from" }
    }

    private func askMerged(into: String, from: [String]) async -> Set<String>? {
        var request = request("POST", "/v1/people/me/merges", sdk: AppGrowStackSDK.name, version: AppGrowStackSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(MergesQuestion(into: into, from: from))
        request.timeoutInterval = 10
        guard let (data, response) = try? await send(request) else { return nil }
        return switch AppGrowStackAnswer(status: response.statusCode) {
        case .accepted: (try? JSONDecoder().decode(MergesAnswer.self, from: data))?.mergedFrom
        case .rejected: []
        case .retryLater: nil
        }
    }

    package func onPersonChange(_ listener: @escaping @Sendable () -> Void) {
        adopted.listen(listener)
    }

    public static func deviceHash(publicKey: String, deviceID: String) -> String {
        SHA256.hash(data: Data("\(publicKey):\(deviceID)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func clientHeader(sdk: String, version: String) -> String {
        "\(app.platform)/\(app.version)/\(sdk)/\(version)"
    }

    public func request(_ method: String, _ path: String, query: [URLQueryItem] = [], sdk: String, version: String) -> URLRequest {
        var components = URLComponents(url: server.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(publicKey)", forHTTPHeaderField: "Authorization")
        request.setValue(clientHeader(sdk: sdk, version: version), forHTTPHeaderField: "AppGrowStack-Client")
        request.setValue(deviceHash, forHTTPHeaderField: "AppGrowStack-Device")
        request.setValue(installID, forHTTPHeaderField: "AppGrowStack-Install")
        request.setValue(app.environment.header, forHTTPHeaderField: "AppGrowStack-Environment")
        return request
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await http.send(request)
    }

    public func stream(_ request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, HTTPURLResponse) {
        try await http.stream(request)
    }
}

public enum AppGrowStackMisconfiguration: String, Sendable, Hashable {
    case signingKeysMissing = "signing_keys_missing"
}

public enum AppGrowStackServer: Sendable, Hashable {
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
    public var platform: String
    public var version: String
    public var build: String
    public var environment: AppEnvironment
    public var lang: String
    public var region: String?

    public var channel: String { environment.channel }

    public init(platform: String = "ios", version: String, build: String, environment: AppEnvironment, lang: String, region: String? = nil) {
        self.platform = platform
        self.version = version
        self.build = build
        self.environment = environment
        self.lang = lang
        self.region = region
    }

    public static func current(environment: AppEnvironment = .current, bundle: Bundle = .main, locale: Locale = .current) -> AppGrowStackApp {
        let info = bundle.infoDictionary ?? [:]
        return AppGrowStackApp(
            version: AppVersion.normalized(info["CFBundleShortVersionString"] as? String),
            build: String((info["CFBundleVersion"] as? String ?? "0").prefix(32)),
            environment: environment,
            lang: bundle.preferredLocalizations.first ?? locale.language.languageCode?.identifier ?? "en",
            region: locale.region?.identifier
        )
    }
}

public protocol AppGrowStackStorage: Sendable {
    var firstSeenAt: Date? { get nonmutating set }
    var personID: String? { get nonmutating set }
}

public struct AppGrowStackIdentity: Sendable, Hashable, Codable {
    public var personID: String
    public var merged: Bool
    public var mergedFrom: String?

    public init(personID: String, merged: Bool, mergedFrom: String? = nil) {
        self.personID = personID
        self.merged = merged
        self.mergedFrom = mergedFrom
    }

    enum CodingKeys: String, CodingKey {
        case personID = "person_id"
        case merged
        case mergedFrom = "merged_from"
    }

    static func validPersonID(_ raw: String) -> String? {
        raw.wholeMatch(of: /uid:[A-Za-z0-9._-]{1,128}|[a-z0-9-]{8,64}/) == nil ? nil : raw
    }
}

final class AppGrowStackAdoptedPerson: Sendable {
    static let signedOut = "none"

    private struct State {
        var header: String?
        var mergedInto: [String: String] = [:]
        var asked: Set<String> = []
        var identities = 0
        var listeners: [@Sendable () -> Void] = []
    }

    struct MergesToAsk {
        let into: String
        let from: Set<String>
        let identity: Int
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ stored: String?) {
        let header = stored == Self.signedOut ? stored : stored.flatMap(AppGrowStackIdentity.validPersonID)
        state = OSAllocatedUnfairLock(initialState: State(header: header))
    }

    var header: String? { state.withLock { $0.header } }

    var value: String? { header.flatMap { $0 == Self.signedOut ? nil : $0 } }

    func merged(_ from: Set<String>) -> Set<String> {
        state.withLock { state in from.filter { state.mergedInto[$0] != nil && state.mergedInto[$0] == state.header } }
    }

    func mergesToAsk(_ from: Set<String>) -> MergesToAsk? {
        guard let into = value else { return nil }
        let known = merged(from).union([into])
        return state.withLock { MergesToAsk(into: into, from: from.subtracting(known).subtracting($0.asked), identity: $0.identities) }
    }

    func settle(_ asking: MergesToAsk, from: [String], merged: Set<String>) {
        state.withLock { state in
            guard state.identities == asking.identity, state.header == asking.into else { return }
            state.asked.formUnion(from)
            for person in from where merged.contains(person) { state.mergedInto[person] = asking.into }
        }
    }

    func become(_ header: String, mergedFrom: String? = nil) {
        let told = state.withLock { state in
            state.identities += 1
            state.asked = []
            state.mergedInto[header] = nil
            if let mergedFrom, mergedFrom != header { state.mergedInto[mergedFrom] = header }
            guard state.header != header else { return [@Sendable () -> Void]() }
            state.header = header
            return state.listeners
        }
        told.forEach { $0() }
    }

    func listen(_ listener: @escaping @Sendable () -> Void) {
        state.withLock { $0.listeners.append(listener) }
    }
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

    public var personID: String? {
        get { defaults.string(forKey: "appgrowstack.person_id") }
        nonmutating set { defaults.set(newValue, forKey: "appgrowstack.person_id") }
    }
}

public final class MemoryAppGrowStackStorage: AppGrowStackStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Date?
    private var storedPersonID: String?

    public init(firstSeenAt: Date? = nil, personID: String? = nil) {
        stored = firstSeenAt
        storedPersonID = personID
    }

    public var personID: String? {
        get { lock.withLock { storedPersonID } }
        set { lock.withLock { storedPersonID = newValue } }
    }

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
    func stream(_ request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, HTTPURLResponse)
}

extension AppGrowStackHTTP {
    public func stream(_ request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, HTTPURLResponse) {
        let (data, response) = try await send(request)
        let chunks = AsyncThrowingStream<Data, any Error> { continuation in
            continuation.yield(data)
            continuation.finish()
        }
        return (chunks, response)
    }
}

public struct URLSessionAppGrowStackHTTP: AppGrowStackHTTP {
    public let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    public func stream(_ request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (Self.lines(of: bytes), http)
    }

    private static func lines(of bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let reading = Task {
                do {
                    var line = Data()
                    for try await byte in bytes {
                        line.append(byte)
                        guard byte == UInt8(ascii: "\n") else { continue }
                        continuation.yield(line)
                        line = Data()
                    }
                    if !line.isEmpty { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                reading.cancel()
                bytes.task.cancel()
            }
        }
    }
}
