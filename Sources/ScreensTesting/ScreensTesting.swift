import Foundation
import ScreensCore

public final class MemoryRemoteScreenBundleStore: RemoteScreenBundleStore, @unchecked Sendable {
    private let lock = NSLock()
    private var bundles: [String: Data]

    public init(_ bundles: [String: Data] = [:]) { self.bundles = bundles }

    public var stored: [String: Data] { lock.withLock { bundles } }
    public func load(sha256: String) -> Data? { lock.withLock { bundles[sha256] } }
    public func save(_ data: Data, sha256: String) { lock.withLock { bundles[sha256] = data } }
    public func prune(keeping keep: Set<String>) { lock.withLock { bundles = bundles.filter { keep.contains($0.key) } } }
}

public final class FakeRemoteScreenBundleFetcher: RemoteScreenBundleFetching, @unchecked Sendable {
    public struct NotFound: Error {}
    private let lock = NSLock()
    private let bundles: [String: Data]
    private var fetched: [String] = []

    public init(_ bundles: [String: Data]) { self.bundles = bundles }

    public var fetches: [String] { lock.withLock { fetched } }

    public func fetch(sha256: String) async throws -> Data {
        lock.withLock { fetched.append(sha256) }
        guard let data = bundles[sha256] else { throw NotFound() }
        return data
    }
}

@MainActor
public final class FakeRemoteScreenPurchasing: RemoteScreenPurchasing {
    public var productsByOffering: [String?: [RemoteScreenProduct]]
    public var result: RemoteScreenPurchaseResult
    public var restoreResult: RemoteScreenRestoreResult
    public private(set) var purchases: [(packageID: String, offering: String?)] = []

    public init(products: [String?: [RemoteScreenProduct]] = [:], result: RemoteScreenPurchaseResult = .purchased,
                restoreResult: RemoteScreenRestoreResult = .nothing) {
        productsByOffering = products
        self.result = result
        self.restoreResult = restoreResult
    }

    public private(set) var offeringsAsked: [String?] = []

    public func products(offering: String?) async -> [RemoteScreenProduct] {
        offeringsAsked.append(offering)
        return productsByOffering[offering] ?? []
    }

    public func purchase(packageID: String, offering: String?) async -> RemoteScreenPurchaseResult {
        purchases.append((packageID, offering))
        return result
    }

    public func restore() async -> RemoteScreenRestoreResult { restoreResult }
}

public final class RecordingRemoteScreenSink: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [RemoteScreenEvent] = []

    public init() {}

    public var events: [RemoteScreenEvent] { lock.withLock { stored } }
    public var names: [String] { events.map(\.name) }

    public var record: @Sendable (RemoteScreenEvent) -> Void {
        { [weak self] event in self?.lock.withLock { self?.stored.append(event) } }
    }
}

public final class ManualRemoteScreenClock: RemoteScreenClock, @unchecked Sendable {
    private let lock = NSLock()
    private var now: Int

    public init(nowMs: Int = 0) { now = nowMs }

    public func nowMs() -> Int { lock.withLock { now } }

    public func advance(ms: Int) { lock.withLock { now += ms } }

    public func sleep(ms: Int) async {
        await Task.yield()
        advance(ms: max(0, ms))
    }
}

@MainActor
public final class FakeRemoteScreenSurface: RemoteScreenSurface {
    public enum Behavior: Sendable, Hashable {
        case ready(height: Double?)
        case silent
        case broken
        case readyFrom(RemoteScreenOrigin)
    }

    public let behavior: Behavior
    public let isWarm: Bool
    public private(set) var delivered: [String] = []
    public private(set) var pauses = 0
    public private(set) var resumes = 0
    public private(set) var tornDown = false
    public var answersReset = true
    public private(set) var isGone = false
    private var readies = 0
    public private(set) var run: RemoteScreenRun?
    private let clock: ManualRemoteScreenClock?
    private let stepMs: Int

    public init(_ behavior: Behavior, warm: Bool = false, clock: ManualRemoteScreenClock? = nil, stepMs: Int = 0) {
        self.behavior = behavior
        isWarm = warm
        self.clock = clock
        self.stepMs = stepMs
    }

    public func processEnded() {
        isGone = true
        run?.broken()
    }

    public static func readyMessage(height: Double?) -> String {
        height.map { #"{"id":1,"method":"ready","args":{"height":\#($0)}}"# } ?? #"{"id":1,"method":"ready"}"#
    }

    public var pushes: [ScreenJSON] {
        delivered.compactMap { text in
            guard let value = try? ScreenJSON(string: text), value.object?["push"] != nil else { return nil }
            return value
        }
    }

    private var origin: RemoteScreenOrigin? {
        run.map { RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: $0.request.screen.sha256) }
    }

    private func sendReady(height: Double?) {
        guard let run, let origin else { return }
        readies += 1
        let message = height.map { #"{"id":\#(readies),"method":"ready","args":{"height":\#($0)}}"# } ?? #"{"id":\#(readies),"method":"ready"}"#
        run.receive(message, from: origin)
    }

    public func start(_ run: RemoteScreenRun) {
        self.run = run
        switch behavior {
        case .ready(let height):
            clock?.advance(ms: stepMs)
            run.pageLoaded()
            clock?.advance(ms: stepMs)
            sendReady(height: height)
        case .silent:
            break
        case .broken:
            run.broken()
        case .readyFrom(let other):
            run.receive(Self.readyMessage(height: nil), from: other)
        }
    }

    public func deliver(_ reply: String) {
        delivered.append(reply)
        guard answersReset, case .ready(let height) = behavior,
              (try? ScreenJSON(string: reply))?.object?["push"]?.string == "reset" else { return }
        sendReady(height: height)
    }

    public func pause() { pauses += 1 }

    public func resume() { resumes += 1 }

    public func tearDown() { tornDown = true }
}
