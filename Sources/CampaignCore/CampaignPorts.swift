import Foundation
import RulesCore

public struct CampaignStoredState: Sendable, Equatable, Codable {
    public var fetchedAt: Date?
    public var etag: String?
    public var firstSeenAt: Date
    public var history: CampaignHistory
    public var reportedRejections: Set<String>
    public var staleReportedVersion: Int?
    public var lastAppVersion: String?
    public var sides: [String: CampaignSide]
    public var paywallDeclines: Int
    public var sessionNumber: Int
    public var backgroundedAt: Date?

    public init(fetchedAt: Date? = nil, etag: String? = nil, firstSeenAt: Date, history: CampaignHistory = .init(),
                reportedRejections: Set<String> = [], staleReportedVersion: Int? = nil,
                lastAppVersion: String? = nil, sides: [String: CampaignSide] = [:], paywallDeclines: Int = 0,
                sessionNumber: Int = 0, backgroundedAt: Date? = nil) {
        self.fetchedAt = fetchedAt
        self.etag = etag
        self.firstSeenAt = firstSeenAt
        self.history = history
        self.reportedRejections = reportedRejections
        self.staleReportedVersion = staleReportedVersion
        self.lastAppVersion = lastAppVersion
        self.sides = sides
        self.paywallDeclines = paywallDeclines
        self.sessionNumber = sessionNumber
        self.backgroundedAt = backgroundedAt
    }

    enum CodingKeys: String, CodingKey {
        case fetchedAt, etag, firstSeenAt, history, reportedRejections, staleReportedVersion, lastAppVersion, sides, paywallDeclines
        case sessionNumber, backgroundedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt)
        etag = try container.decodeIfPresent(String.self, forKey: .etag)
        firstSeenAt = try container.decode(Date.self, forKey: .firstSeenAt)
        history = try container.decodeIfPresent(CampaignHistory.self, forKey: .history) ?? .init()
        reportedRejections = try container.decodeIfPresent(Set<String>.self, forKey: .reportedRejections) ?? []
        staleReportedVersion = try container.decodeIfPresent(Int.self, forKey: .staleReportedVersion)
        lastAppVersion = try container.decodeIfPresent(String.self, forKey: .lastAppVersion)
        sides = try container.decodeIfPresent([String: CampaignSide].self, forKey: .sides) ?? [:]
        paywallDeclines = try container.decodeIfPresent(Int.self, forKey: .paywallDeclines) ?? 0
        sessionNumber = try container.decodeIfPresent(Int.self, forKey: .sessionNumber) ?? 0
        backgroundedAt = try container.decodeIfPresent(Date.self, forKey: .backgroundedAt)
    }
}

public protocol CampaignStorage: Sendable {
    func loadSet() async -> Data?
    func saveSet(_ data: Data) async
    func loadState() async -> CampaignStoredState?
    func saveState(_ state: CampaignStoredState) async
}

public struct FileCampaignStorage: CampaignStorage {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory.appending(path: "campaigns", directoryHint: .isDirectory)
    }

    public func loadSet() async -> Data? { try? Data(contentsOf: file("set.json")) }
    public func saveSet(_ data: Data) async { write(data, to: "set.json") }

    public func loadState() async -> CampaignStoredState? {
        guard let data = try? Data(contentsOf: file("state.json")) else { return nil }
        return try? Self.decoder.decode(CampaignStoredState.self, from: data)
    }

    public func saveState(_ state: CampaignStoredState) async {
        guard let data = try? Self.encoder.encode(state) else { return }
        write(data, to: "state.json")
    }

    private func file(_ name: String) -> URL { directory.appending(path: name) }

    private func write(_ data: Data, to name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(name), options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()
}

extension CampaignStorage where Self == FileCampaignStorage {
    public static var applicationSupport: FileCampaignStorage {
        FileCampaignStorage(directory: URL.applicationSupportDirectory)
    }
}

public enum CampaignFetchResult: Sendable, Equatable {
    case notModified
    case fetched(Data, etag: String?)
    case bundled(Data, etag: String?)
}

public protocol CampaignSetFetching: Sendable {
    var signingKeys: [SigningKey] { get }
    func fetch(etag: String?) async throws -> CampaignFetchResult
}

public struct CampaignSetFetchFailure: Error, Equatable {
    public let status: Int
    public init(status: Int) { self.status = status }
}

public struct BundledCampaignSetFetcher: CampaignSetFetching {
    public struct Missing: Error, Equatable {
        public let resource: String
    }

    public let signingKeys: [SigningKey] = []
    private let data: Data?
    private let resource: String

    public init(resource: String, bundle: Bundle = .main) {
        self.resource = resource
        data = bundle.url(forResource: resource, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    public init(data: Data) {
        resource = "data"
        self.data = data
    }

    public var etag: String? {
        data.map { bytes in
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
            let hex = String(hash, radix: 16)
            return "\"bundled-\(String(repeating: "0", count: 16 - hex.count) + hex)\""
        }
    }

    public func fetch(etag current: String?) async throws -> CampaignFetchResult {
        guard let data else { throw Missing(resource: resource) }
        return current == etag ? .notModified : .bundled(data, etag: etag)
    }
}

public protocol CampaignClock: Sendable {
    var now: Date { get }
    func sleep(seconds: Double) async throws
}

public struct SystemCampaignClock: CampaignClock {
    public init() {}
    public var now: Date { Date() }
    public func sleep(seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
}

public protocol CampaignImagePrefetching: Sendable {
    func prefetch(_ url: URL) async -> Bool
}

public struct URLSessionImagePrefetcher: CampaignImagePrefetching {
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func prefetch(_ url: URL) async -> Bool {
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}

public protocol CampaignEventObserving: Sendable {
    func observe(_ name: String, _ props: [String: CampaignValue])
}
