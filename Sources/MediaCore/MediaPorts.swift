import CryptoKit
import Foundation

public enum MediaCatalogFetch: Sendable, Hashable {
    case fetched(Data, etag: String?, country: String?)
    case notModified(country: String?)
}

public protocol MediaCatalogSource: Sendable {
    func fetch(etag: String?) async throws -> MediaCatalogFetch
}

public struct MediaSavedCatalog: Sendable, Hashable {
    public var data: Data
    public var etag: String?

    public init(data: Data, etag: String?) {
        self.data = data
        self.etag = etag
    }
}

public protocol MediaCatalogStorage: Sendable {
    func load() -> MediaSavedCatalog?
    func save(_ catalog: MediaSavedCatalog)
    var country: String? { get nonmutating set }
}

public final class MemoryMediaCatalogStorage: MediaCatalogStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: MediaSavedCatalog?
    private var savedCountry: String?

    public init(catalog: MediaSavedCatalog? = nil, country: String? = nil) {
        saved = catalog
        savedCountry = country
    }

    public func load() -> MediaSavedCatalog? { lock.withLock { saved } }

    public func save(_ catalog: MediaSavedCatalog) { lock.withLock { saved = catalog } }

    public var country: String? {
        get { lock.withLock { savedCountry } }
        set { lock.withLock { savedCountry = newValue } }
    }
}

public struct FileMediaCatalogStorage: MediaCatalogStorage {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public static func applicationSupport(_ name: String, fileManager: FileManager = .default) -> FileMediaCatalogStorage {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        return FileMediaCatalogStorage(directory: base.appending(path: name, directoryHint: .isDirectory))
    }

    private var catalogURL: URL { directory.appending(path: "catalog.json") }
    private var etagURL: URL { directory.appending(path: "etag") }
    private var countryURL: URL { directory.appending(path: "country") }

    public func load() -> MediaSavedCatalog? {
        guard let data = try? Data(contentsOf: catalogURL) else { return nil }
        return MediaSavedCatalog(data: data, etag: read(etagURL))
    }

    public func save(_ catalog: MediaSavedCatalog) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? catalog.data.write(to: catalogURL, options: .atomic)
        write(catalog.etag, to: etagURL)
    }

    public var country: String? {
        get { read(countryURL) }
        nonmutating set {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            write(newValue, to: countryURL)
        }
    }

    private func read(_ url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8)).flatMap { $0.isEmpty ? nil : $0 }
    }

    private func write(_ value: String?, to url: URL) {
        if let value { try? Data(value.utf8).write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
    }
}

public protocol MediaDownloader: Sendable {
    func download(_ url: URL) async throws -> Data
}

public struct MediaDownloadFailure: Error, Sendable, Hashable {
    public let status: Int

    public init(status: Int) { self.status = status }
}

public struct URLSessionMediaDownloader: MediaDownloader {
    public let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func download(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 60))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else { throw MediaDownloadFailure(status: status) }
        return data
    }
}

public struct MediaPrivateGrant: Sendable, Hashable {
    public let urls: [String: URL]
    public let until: Date

    public init(urls: [String: URL], until: Date) {
        self.urls = urls
        self.until = until
    }
}

public enum MediaPrivateURLError: Error, Sendable, Hashable {
    case notEntitled
    case failed(status: Int)
}

public protocol MediaPrivateURLSource: Sendable {
    func urls(for sha256s: [String]) async throws -> MediaPrivateGrant
}

public enum MediaHash {
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public enum MediaBundled {
    public static func name(for key: String) -> String {
        "media_" + key.replacingOccurrences(of: ".", with: "_")
    }
}
