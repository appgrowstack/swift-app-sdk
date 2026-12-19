import CryptoKit
import Foundation

public protocol RemoteScreenBundleFetching: Sendable {
    func fetch(sha256: String) async throws -> Data
}

public protocol RemoteScreenBundleStore: Sendable {
    func load(sha256: String) -> Data?
    func save(_ data: Data, sha256: String)
    func prune(keeping keep: Set<String>)
}

public struct FileRemoteScreenBundleStore: RemoteScreenBundleStore {
    public let directory: URL

    public init(directory: URL = URL.applicationSupportDirectory) {
        self.directory = directory.appending(path: "screens/bundles", directoryHint: .isDirectory)
    }

    private func file(_ sha256: String) -> URL { directory.appending(path: "\(sha256).html") }

    public func load(sha256: String) -> Data? {
        guard RemoteScreenSpec.isSHA256(sha256) else { return nil }
        return try? Data(contentsOf: file(sha256))
    }

    public func save(_ data: Data, sha256: String) {
        guard RemoteScreenSpec.isSHA256(sha256) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(sha256), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func prune(keeping keep: Set<String>) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path()) else { return }
        for name in names where name.hasSuffix(".html") && !keep.contains(String(name.dropLast(5))) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }
}

public final class RemoteScreenBundles: Sendable {
    public static let maxBytes = 4 * 1024 * 1024

    private let fetcher: any RemoteScreenBundleFetching
    private let store: any RemoteScreenBundleStore

    public init(fetcher: any RemoteScreenBundleFetching, store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore()) {
        self.fetcher = fetcher
        self.store = store
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func seed(_ bundles: [String: Data]) {
        for (sha256, data) in bundles where RemoteScreenSpec.isSHA256(sha256) && data.count <= Self.maxBytes && Self.sha256(data) == sha256 {
            if store.load(sha256: sha256) == nil { store.save(data, sha256: sha256) }
        }
    }

    @discardableResult
    public func prefetch(_ screens: [RemoteScreenSpec]) async -> Set<String> {
        let wanted = Set(screens.map(\.sha256).filter(RemoteScreenSpec.isSHA256))
        var ready: Set<String> = []
        await withTaskGroup(of: String?.self) { group in
            for sha in wanted {
                group.addTask { [store, fetcher] in
                    if let kept = store.load(sha256: sha), Self.sha256(kept) == sha { return sha }
                    guard let data = try? await fetcher.fetch(sha256: sha), data.count <= Self.maxBytes,
                          Self.sha256(data) == sha else { return nil }
                    store.save(data, sha256: sha)
                    return sha
                }
            }
            for await sha in group { if let sha { ready.insert(sha) } }
        }
        store.prune(keeping: wanted)
        return ready
    }

    @concurrent
    public func stored(sha256: String) async -> RemoteScreenStoredBundle {
        guard let data = store.load(sha256: sha256) else { return .missing }
        return Self.sha256(data) == sha256 ? .ready(data) : .mismatch
    }

    @concurrent
    public func storedOrFetched(sha256: String) async -> RemoteScreenStoredBundle {
        let kept = await stored(sha256: sha256)
        guard case .missing = kept, RemoteScreenSpec.isSHA256(sha256) else { return kept }
        guard let data = try? await fetcher.fetch(sha256: sha256), data.count <= Self.maxBytes else { return .missing }
        guard Self.sha256(data) == sha256 else { return .mismatch }
        store.save(data, sha256: sha256)
        return .ready(data)
    }
}

public enum RemoteScreenStoredBundle: Sendable, Hashable {
    case missing
    case mismatch
    case ready(Data)

    public var hash: RemoteScreenStoredHash {
        switch self {
        case .missing: .missing
        case .mismatch: .mismatch
        case .ready: .matches
        }
    }
}

public enum RemoteScreenStoredHash: Sendable, Hashable {
    case missing
    case mismatch
    case matches
}

public enum RemoteScreenSelection {
    public struct Outcome: Sendable, Hashable {
        public let shown: String?
        public let sha256: String?
        public let failed: [Failed]
    }

    public struct Failed: Sendable, Hashable {
        public let screen: String
        public let reason: RemoteScreenFailure

        public init(screen: String, reason: RemoteScreenFailure) {
            self.screen = screen
            self.reason = reason
        }
    }

    public static func failure(_ spec: RemoteScreenSpec, platform: String = CampaignSDK.platform, hostVersion: String = CampaignSDK.version,
                               stored: RemoteScreenStoredHash) -> RemoteScreenFailure? {
        guard let min = spec.minHost[platform], hostIsAtLeast(hostVersion, min) else { return .hostTooOld }
        switch stored {
        case .missing: return .bundleMissing
        case .mismatch: return .hashMismatch
        case .matches: return nil
        }
    }

    public static func choose(show: String, screens: [String: RemoteScreenSpec], platform: String = CampaignSDK.platform,
                              hostVersion: String = CampaignSDK.version, stored: (String) -> RemoteScreenStoredHash) -> Outcome {
        var failed: [Failed] = []
        var seen: Set<String> = []
        var current = show
        while current != "skip", seen.insert(current).inserted, let spec = screens[current] {
            guard let reason = failure(spec, platform: platform, hostVersion: hostVersion, stored: stored(spec.sha256)) else {
                return Outcome(shown: current, sha256: spec.sha256, failed: failed)
            }
            failed.append(Failed(screen: current, reason: reason))
            current = spec.fallback.text
        }
        return Outcome(shown: nil, sha256: nil, failed: failed)
    }

    static func hostIsAtLeast(_ have: String, _ want: String) -> Bool {
        guard let have = numbers(have), let want = numbers(want) else { return false }
        return !have.lexicographicallyPrecedes(want)
    }

    private static func numbers(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var out: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ ("0"..."9").contains($0) }), let number = Int(part) else { return nil }
            out.append(number)
        }
        while out.count < 3 { out.append(0) }
        return out
    }
}
