import CampaignCore
import Foundation
import os
import RulesCore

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

public actor MemoryScreenSurfaceStore: ScreenSurfaceStore {
    public private(set) var stored: Data?

    public init(_ stored: Data? = nil) { self.stored = stored }

    public func load() -> Data? { stored }
    public func save(_ data: Data) { stored = data }
    public func remove() { stored = nil }
}

public actor FakeScreenSurfaceFetcher: ScreenSurfaceFetching {
    public private(set) var asks: [ScreenSurfaceAsk] = []
    public private(set) var composeTokens: [String] = []
    public private(set) var reports: [String] = []
    public private(set) var ended = 0
    private let signedIn: OSAllocatedUnfairLock<String?>
    private var token: String?
    private var open: [AsyncThrowingStream<Data, any Error>.Continuation] = []

    public init(person: String? = "person", token: String? = "token") {
        signedIn = OSAllocatedUnfairLock(initialState: person)
        self.token = token
    }

    public func signIn(_ person: String?, token: String?) {
        signedIn.withLock { $0 = person }
        self.token = token
    }

    public nonisolated func person() -> String? { signedIn.withLock { $0 } }

    public func userToken() -> String? { token }

    public func compose(_ ask: ScreenSurfaceAsk, userToken: String) -> AsyncThrowingStream<Data, any Error> {
        asks.append(ask)
        composeTokens.append(userToken)
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
        continuation.onTermination = { [weak self] _ in Task { await self?.end() } }
        open.append(continuation)
        return stream
    }

    public func send(_ text: String, to index: Int = 0) { open[index].yield(Data(text.utf8)) }

    public func finish(_ index: Int = 0, throwing error: (any Error)? = nil) { open[index].finish(throwing: error) }

    public func reportBad(call: String, userToken: String) { reports.append(call) }

    private func end() { ended += 1 }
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
        run?.gone()
    }

    public static func readyMessage(height: Double?) -> String {
        height.map { #"{"id":1,"method":"ready","args":{"height":\#($0)}}"# } ?? #"{"id":1,"method":"ready"}"#
    }

    public var pushes: [JSONValue] {
        delivered.compactMap { text in
            guard let value = JSONValue.parse(text), value.object?["push"] != nil else { return nil }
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
              JSONValue.parse(reply)?.object?["push"]?.string == "reset" else { return }
        sendReady(height: height)
    }

    public func pause() { pauses += 1 }

    public func resume() { resumes += 1 }

    public func tearDown() { tornDown = true }
}
