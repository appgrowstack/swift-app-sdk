import AppEnvironment
import AppGrowStackCore
import CampaignCore
import CryptoKit
import Foundation
import PreviewCore
import RulesCore
import Security

public enum PreviewSDK {
    public static let name = "swift-app-preview"
    public static let version = "0.33.0"
}

public enum PreviewFailure: Error, Sendable, Hashable {
    case production
    case badLink
    case notPaired
    case refused(status: Int)
    case malformed
    case mismatch
}

public struct PreviewSession: Sendable, Hashable, Codable {
    public var token: String
    public var org: String
    public var expiresAt: Int

    enum CodingKeys: String, CodingKey {
        case token, org
        case expiresAt = "expires_at"
    }

    public init(token: String, org: String, expiresAt: Int) {
        self.token = token
        self.org = org
        self.expiresAt = expiresAt
    }
}

public protocol PreviewSessionStore: Sendable {
    func load() -> PreviewSession?
    func save(_ session: PreviewSession?)
}

public final class MemoryPreviewSessionStore: PreviewSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: PreviewSession?

    public init(_ session: PreviewSession? = nil) { stored = session }

    public func load() -> PreviewSession? { lock.withLock { stored } }
    public func save(_ session: PreviewSession?) { lock.withLock { stored = session } }
}

public struct KeychainPreviewSessionStore: PreviewSessionStore {
    public static let service = "com.appgrowstack.preview"
    public static let account = "session"

    public init() {}

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    public func load() -> PreviewSession? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(PreviewSession.self, from: data)
    }

    public func save(_ session: PreviewSession?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

public enum PreviewLink {
    public static let host = "preview.appgrowstack.com"
    public static let pairPath = "/pair/"

    public static func pairToken(in url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.host()?.lowercased() == host else { return nil }
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix(pairPath) else { return nil }
        let token = String(path.dropFirst(pairPath.count))
        return token.wholeMatch(of: /[A-Za-z0-9]{32}/) == nil ? nil : token
    }
}

public final class PreviewAppGrowStack: Sendable {
    public let server: AppGrowStackServer
    public let environment: AppEnvironment
    public let deviceHash: String
    public let deviceName: String
    let http: any AppGrowStackHTTP
    let sessions: any PreviewSessionStore
    private let cached = PreviewCatalogCache()

    public init(environment: AppEnvironment = .current, deviceName: String, server: AppGrowStackServer = .production,
                deviceStore: any AppGrowStackDeviceStore = KeychainAppGrowStackDeviceStore(),
                sessions: any PreviewSessionStore = KeychainPreviewSessionStore(), http: any AppGrowStackHTTP = URLSessionAppGrowStackHTTP()) {
        self.environment = environment
        self.deviceName = deviceName
        self.server = server
        self.deviceHash = Self.deviceHash(deviceID: deviceStore.deviceID())
        self.sessions = sessions
        self.http = http
    }

    public static func deviceHash(deviceID: String) -> String {
        SHA256.hash(data: Data("preview:\(deviceID)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public var session: PreviewSession? { sessions.load() }

    public func forget() {
        sessions.save(nil)
        cached.clear()
    }

    func request(_ method: String, _ path: String, token: String?) -> URLRequest {
        var request = URLRequest(url: server.baseURL.appending(path: path), timeoutInterval: 20)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue("ios/\(PreviewSDK.version)/\(PreviewSDK.name)/\(PreviewSDK.version)", forHTTPHeaderField: "AppGrowStack-Client")
        request.setValue(deviceHash, forHTTPHeaderField: "AppGrowStack-Device")
        request.setValue(environment.header, forHTTPHeaderField: "AppGrowStack-Environment")
        return request
    }

    private func sandboxOnly() throws {
        guard environment.isSandbox else { throw PreviewFailure.production }
    }

    private func token() throws -> String {
        guard let session = sessions.load() else { throw PreviewFailure.notPaired }
        return session.token
    }

    @discardableResult
    public func pair(url: URL) async throws -> PreviewSession {
        try sandboxOnly()
        guard let pairToken = PreviewLink.pairToken(in: url) else { throw PreviewFailure.badLink }
        var request = request("POST", "/v1/preview/devices", token: nil)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["pair_token": pairToken, "name": deviceName, "platform": "ios"])
        let (data, response) = try await http.send(request)
        guard response.statusCode == 201 else { throw PreviewFailure.refused(status: response.statusCode) }
        guard let session = try? JSONDecoder().decode(PreviewSession.self, from: data),
              session.token.wholeMatch(of: /pv_[A-Za-z0-9]{40}/) != nil else { throw PreviewFailure.malformed }
        sessions.save(session)
        cached.clear()
        return session
    }

    public func catalog() async throws -> PreviewCatalog {
        try sandboxOnly()
        var request = request("GET", "/v1/preview/catalog", token: try token())
        let held = cached.value
        if let held { request.setValue(held.etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await http.send(request)
        if response.statusCode == 304, let held { return held.catalog }
        guard response.statusCode == 200 else {
            if response.statusCode == 401 { sessions.save(nil) }
            throw PreviewFailure.refused(status: response.statusCode)
        }
        guard let catalog = try? PreviewCatalog.decode(data) else { throw PreviewFailure.malformed }
        if let etag = response.value(forHTTPHeaderField: "ETag") { cached.value = PreviewCatalogCache.Entry(etag: etag, catalog: catalog) }
        return catalog
    }

    public func pattern(_ pattern: PreviewPattern) async throws -> Data {
        try sandboxOnly()
        let (data, response) = try await http.send(request("GET", "/v1/preview/patterns/\(pattern.sha256)", token: try token()))
        guard response.statusCode == 200 else { throw PreviewFailure.refused(status: response.statusCode) }
        guard RemoteScreenBundles.sha256(data) == pattern.sha256 else { throw PreviewFailure.mismatch }
        return data
    }

    public func themed(_ html: Data, css: String?) -> Data {
        guard let css, let text = String(data: html, encoding: .utf8), let themed = PreviewTheme.applying(css, to: text) else { return html }
        return Data(themed.utf8)
    }

    public func bundleFetcher(publicKey: String) -> PreviewScreenBundleFetcher {
        PreviewScreenBundleFetcher(stack: self, publicKey: publicKey)
    }

    public func bundles(publicKey: String, store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore()) -> RemoteScreenBundles {
        RemoteScreenBundles(fetcher: bundleFetcher(publicKey: publicKey), store: store)
    }

    public static let discard: @Sendable (RemoteScreenEvent) -> Void = { _ in }
}

public struct PreviewScreenBundleFetcher: RemoteScreenBundleFetching {
    let stack: PreviewAppGrowStack
    let publicKey: String

    public func fetch(sha256: String) async throws -> Data {
        guard stack.environment.isSandbox else { throw PreviewFailure.production }
        let (data, response) = try await stack.http.send(stack.request("GET", "/v1/screens/bundles/\(publicKey)/\(sha256)", token: nil))
        guard response.statusCode == 200 else { throw PreviewFailure.refused(status: response.statusCode) }
        return data
    }
}

final class PreviewCatalogCache: @unchecked Sendable {
    struct Entry {
        var etag: String
        var catalog: PreviewCatalog
    }

    private let lock = NSLock()
    private var stored: Entry?

    var value: Entry? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func clear() { value = nil }
}

public enum PreviewScreenMapping {
    public static func spec(_ screen: PreviewScreen) -> RemoteScreenSpec? {
        spec(id: screen.screen, bundle: screen.bundle)
    }

    public static func spec(id: String, bundle: PreviewBundle) -> RemoteScreenSpec? {
        guard let kind = RemoteScreenKind(rawValue: bundle.kind), let fallback = RemoteScreenFallback(bundle.fallback) else { return nil }
        return RemoteScreenSpec(id: id, sha256: bundle.sha256, kind: kind, minHost: bundle.minHost, fallback: fallback, facts: bundle.facts,
                                swipeToClose: bundle.dismiss?.swipe ?? true,
                                presentation: bundle.presentation.flatMap(RemoteScreenPresentation.init(rawValue:)) ?? .full, bytes: bundle.bytes,
                                scriptSHA256: bundle.scriptSHA256, close: bundle.close.flatMap(RemoteScreenClose.init(rawValue:)),
                                surface: bundle.surface.flatMap(ScreenSurfaceSpec.init(json:)))
    }

    public static func spec(_ pattern: PreviewPattern) -> RemoteScreenSpec? {
        guard let kind = RemoteScreenKind(rawValue: pattern.kind) else { return nil }
        return RemoteScreenSpec(id: pattern.pattern, sha256: pattern.sha256, kind: kind, minHost: [CampaignSDK.platform: CampaignSDK.version], bytes: pattern.bytes,
                                scriptSHA256: pattern.scriptSHA256)
    }

    public static func fixture(_ json: JSONValue?) -> RemoteScreenFixture? {
        guard let json else { return nil }
        return RemoteScreenFixture(json: json)
    }

    public static func setup(_ spec: RemoteScreenSpec, fixture: RemoteScreenFixture, lang: String) -> RemoteScreenHostSetup {
        RemoteScreenFixtureSetup.setup(screen: spec.id, sha256: spec.sha256, kind: spec.kind, fixture: fixture, lang: lang)
    }
}
