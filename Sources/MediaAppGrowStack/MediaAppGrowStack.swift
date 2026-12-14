import AppGrowStackCore
import ConfigCore
import Foundation
import MediaCore

public struct MediaCatalogFetchFailure: Error, Sendable, Hashable {
    public let status: Int

    public init(status: Int) { self.status = status }
}

public struct MediaCatalogSignatureFailure: Error, Sendable, Hashable {}

public struct AppGrowStackMediaCatalogSource: MediaCatalogSource {
    public static let countryHeader = "AppGrowStack-Country"

    let stack: AppGrowStack
    let publicKeys: [ConfigSigningKey]

    public func fetch(etag: String?) async throws -> MediaCatalogFetch {
        var request = stack.request("GET", "/v1/media/catalogs/\(stack.publicKey)", sdk: MediaSDK.name, version: MediaSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await stack.send(request)
        let country = Self.country(response.value(forHTTPHeaderField: Self.countryHeader))
        switch response.statusCode {
        case 200:
            guard ConfigSignature.verify(data, keys: publicKeys) else { throw MediaCatalogSignatureFailure() }
            return .fetched(data, etag: response.value(forHTTPHeaderField: "ETag"), country: country)
        case 304:
            return .notModified(country: country)
        default:
            throw MediaCatalogFetchFailure(status: response.statusCode)
        }
    }

    static func country(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces).uppercased(), raw.wholeMatch(of: /[A-Z]{2}/) != nil, raw != "XX", raw != "T1" else { return nil }
        return raw
    }
}

public struct AppGrowStackMediaPrivateURLs: MediaPrivateURLSource {
    public static let userHeader = "AppGrowStack-User"
    public static let maxItems = 50

    let stack: AppGrowStack
    let userToken: @Sendable () async -> String?

    public func urls(for sha256s: [String]) async throws -> MediaPrivateGrant {
        guard let token = await userToken(), !token.isEmpty else { throw MediaPrivateURLError.notEntitled }
        var urls: [String: URL] = [:]
        var until = Date.distantFuture
        for start in stride(from: 0, to: sha256s.count, by: Self.maxItems) {
            let chunk = Array(sha256s[start ..< min(start + Self.maxItems, sha256s.count)])
            let grant = try await send(chunk, token: token)
            urls.merge(grant.urls) { _, new in new }
            until = min(until, grant.until)
        }
        return MediaPrivateGrant(urls: urls, until: until)
    }

    private func send(_ items: [String], token: String) async throws -> MediaPrivateGrant {
        struct Body: Encodable { let items: [String] }
        struct Answer: Decodable {
            let urls: [String: String]
            let until: Double
        }
        var request = stack.request("POST", "/v1/media/private-urls", sdk: MediaSDK.name, version: MediaSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: Self.userHeader)
        request.timeoutInterval = 10
        request.httpBody = try JSONEncoder().encode(Body(items: items))
        let (data, response) = try await stack.send(request)
        switch response.statusCode {
        case 200 ..< 300:
            guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw MediaPrivateURLError.failed(status: response.statusCode) }
            return MediaPrivateGrant(urls: answer.urls.compactMapValues(URL.init(string:)), until: Date(timeIntervalSince1970: answer.until / 1000))
        case 401, 403:
            throw MediaPrivateURLError.notEntitled
        default:
            throw MediaPrivateURLError.failed(status: response.statusCode)
        }
    }
}

public struct AppGrowStackMediaDownloader: MediaDownloader {
    let stack: AppGrowStack

    public func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue(stack.clientHeader(sdk: MediaSDK.name, version: MediaSDK.version), forHTTPHeaderField: "AppGrowStack-Client")
        let (data, response) = try await stack.send(request)
        guard (200 ..< 300).contains(response.statusCode) else { throw MediaDownloadFailure(status: response.statusCode) }
        return data
    }
}

extension AppGrowStack {
    public static let mediaDirectoryName = "appgrowstack-media"

    public func mediaSource(publicKeys: [ConfigSigningKey] = []) -> AppGrowStackMediaCatalogSource {
        AppGrowStackMediaCatalogSource(stack: self, publicKeys: publicKeys)
    }

    public func mediaPrivateURLs(userToken: @escaping @Sendable () async -> String?) -> AppGrowStackMediaPrivateURLs {
        AppGrowStackMediaPrivateURLs(stack: self, userToken: userToken)
    }

    public func mediaDownloader() -> AppGrowStackMediaDownloader {
        AppGrowStackMediaDownloader(stack: self)
    }

    public func mediaContext(appearance: MediaAppearance = .light, scale: Double = 2) -> MediaContext {
        MediaContext(lang: app.lang, platform: app.platform, segments: segments, appearance: appearance, avif: true, scale: scale)
    }

    @discardableResult
    public func startMedia(
        storage: any MediaCatalogStorage = FileMediaCatalogStorage.applicationSupport(AppGrowStack.mediaDirectoryName),
        files: MediaFileStore = .caches(AppGrowStack.mediaDirectoryName),
        publicKeys: [ConfigSigningKey] = [],
        userToken: (@Sendable () async -> String?)? = nil,
        appearance: @escaping @Sendable () -> MediaAppearance = { .light },
        scale: @escaping @Sendable () -> Double = { 2 },
        now: @escaping @Sendable () -> Date = { Date() },
        record: @escaping @Sendable (MediaFailure) -> Void
    ) -> MediaLibrary {
        let library = MediaLibrary(
            source: mediaSource(publicKeys: publicKeys),
            storage: storage,
            files: files,
            downloader: mediaDownloader(),
            privateURLs: userToken.map(mediaPrivateURLs(userToken:)),
            now: now,
            context: { [self] in mediaContext(appearance: appearance(), scale: scale()) },
            record: record
        )
        MediaLibrary.current = library
        return library
    }
}
