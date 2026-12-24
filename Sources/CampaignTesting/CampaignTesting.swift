import CampaignCore
import Foundation
import RulesCore

public actor FakeCampaignSetFetcher: CampaignSetFetching {
    public enum Response: Sendable {
        case set(Data, etag: String?)
        case bundled(Data, etag: String?)
        case notModified
        case offline
        case status(Int)
    }

    public struct Offline: Error {}

    private var queue: [Response]
    public private(set) var requestedETags: [String?] = []
    public nonisolated let signingKeys: [SigningKey]

    public init(_ responses: [Response] = [], signingKeys: [SigningKey] = []) {
        self.queue = responses
        self.signingKeys = signingKeys
    }

    public func enqueue(_ response: Response) { queue.append(response) }

    public func enqueue(json: String, etag: String? = nil) { queue.append(.set(Data(json.utf8), etag: etag)) }

    public func fetch(etag: String?) async throws -> CampaignFetchResult {
        requestedETags.append(etag)
        guard !queue.isEmpty else { throw Offline() }
        switch queue.removeFirst() {
        case .set(let data, let etag): return .fetched(data, etag: etag)
        case .bundled(let data, let etag): return .bundled(data, etag: etag)
        case .notModified: return .notModified
        case .offline: throw Offline()
        case .status(let status): throw CampaignSetFetchFailure(status: status)
        }
    }
}

public final class FakeCampaignClock: CampaignClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    public init(_ now: Date = Date(timeIntervalSince1970: 1_765_000_000)) { current = now }

    public var now: Date { lock.withLock { current } }

    public func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }

    public func set(_ date: Date) { lock.withLock { current = date } }

    public func sleep(seconds: Double) async throws {
        advance(by: seconds)
        await Task.yield()
    }
}

public actor InMemoryCampaignStorage: CampaignStorage {
    public private(set) var setData: Data?
    public private(set) var state: CampaignStoredState?

    public init(setData: Data? = nil, state: CampaignStoredState? = nil) {
        self.setData = setData
        self.state = state
    }

    public func loadSet() async -> Data? { setData }
    public func saveSet(_ data: Data) async { setData = data }
    public func loadState() async -> CampaignStoredState? { state }
    public func saveState(_ state: CampaignStoredState) async { self.state = state }
}

public final class CampaignEventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [CampaignEvent] = []

    public init() {}

    public var events: [CampaignEvent] { lock.withLock { stored } }
    public var names: [String] { events.map(\.name) }

    public func events(named name: String) -> [CampaignEvent] { events.filter { $0.name == name } }

    public func clear() { lock.withLock { stored.removeAll() } }

    public var record: @Sendable (CampaignEvent) -> Void {
        { [weak self] event in self?.lock.withLock { self?.stored.append(event) } }
    }
}

public struct FakeImagePrefetcher: CampaignImagePrefetching {
    public let available: Set<URL>?

    public init(available: Set<URL>? = nil) { self.available = available }

    public func prefetch(_ url: URL) async -> Bool { available?.contains(url) ?? true }
}
