import Foundation
import RulesCore
import SurfaceCore

public protocol ScreenSurfaceFetching: Sendable {
    func person() -> String?
    func userToken() async -> String?
    func compose(_ ask: ScreenSurfaceAsk, userToken: String) async throws -> AsyncThrowingStream<Data, any Error>
    func reportBad(call: String, userToken: String) async throws
}

@MainActor
public final class ScreenSurfaces {
    public static let limitMs = 20_000
    static let lookupMs = 100

    private let fetcher: any ScreenSurfaceFetching
    private let store: any ScreenSurfaceStore
    private let clock: any RemoteScreenClock
    private var archive = ScreenSurfaceArchive()
    private var loading: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var running: [ScreenSurfaceComposition.Key: ScreenSurfaceComposition] = [:]

    public init(fetcher: any ScreenSurfaceFetching, store: any ScreenSurfaceStore = FileScreenSurfaceStore(),
                clock: any RemoteScreenClock = SystemRemoteScreenClock()) {
        self.fetcher = fetcher
        self.store = store
        self.clock = clock
    }

    public func prepare(_ ask: ScreenSurfaceAsk) async -> Bool {
        await prepare(ask, for: person())
    }

    func prepare(_ ask: ScreenSurfaceAsk, for person: String?) async -> Bool {
        let feed = open(ask, for: person)
        return await withTaskCancellationHandler {
            await feed.finished()
        } onCancel: {
            Task { @MainActor in feed.stop() }
        }
    }

    public func keepOnly(sha256s: Set<String>) async {
        await load()
        become(person())
        if archive.keepOnly(sha256s: sha256s) { persist() }
    }

    func personChanged() {
        cutOthers(than: person())
        Task {
            await load()
            become(person())
        }
    }

    var hasPerson: Bool { person() != nil }

    func keeps(_ ask: ScreenSurfaceAsk) -> Bool {
        archive.person == person() && archive.find(ask.key) != nil
    }

    func open(_ ask: ScreenSurfaceAsk, for person: String?) -> ScreenSurfaceFeed {
        let feed = ScreenSurfaceFeed(ask: ask, person: person)
        feed.onReport = { [fetcher] call in Self.report(call, to: fetcher) }
        feed.limit = Task { [weak feed, clock] in
            await clock.sleep(ms: Self.limitMs)
            guard !Task.isCancelled else { return }
            feed?.receive(ScreenSurface(state: .failed))
        }
        feed.lookup = Task { await self.start(feed) }
        return feed
    }

    func lookedUp(_ feed: ScreenSurfaceFeed) async {
        await BoundedWait.finished(within: Self.lookupMs, clock: clock) { await feed.lookup?.value }
    }

    func belongsToCurrentPerson(_ feed: ScreenSurfaceFeed) -> Bool {
        feed.person == person()
    }

    func written() async {
        await writing?.value
    }

    private func start(_ feed: ScreenSurfaceFeed) async {
        await load()
        let person = person()
        become(person)
        guard feed.isOpen else { return }
        guard let person, feed.person == person else { return feed.receive(ScreenSurface(state: .failed)) }
        if let kept = archive.find(feed.ask.key) {
            feed.call = kept.call
            return feed.receive(ScreenSurface(state: .done, operations: kept.operations))
        }
        let key = ScreenSurfaceComposition.Key(person: person, ask: feed.ask.key)
        (running[key] ?? begin(key, feed.ask)).join(feed)
    }

    private func begin(_ key: ScreenSurfaceComposition.Key, _ ask: ScreenSurfaceAsk) -> ScreenSurfaceComposition {
        let composition = ScreenSurfaceComposition(screen: ask.sha256)
        running[key] = composition
        let reading = Task { [weak composition] in
            guard let composition else { return }
            await self.read(composition, ask, for: key.person)
            self.finish(composition, key)
        }
        composition.onAbandoned = { [weak self, weak composition] in
            reading.cancel()
            guard let self, self.running[key] === composition else { return }
            self.running[key] = nil
        }
        return composition
    }

    private func read(_ composition: ScreenSurfaceComposition, _ ask: ScreenSurfaceAsk, for person: String) async {
        var reader = ScreenSurfaceStreamReader()
        do {
            guard let token = await fetcher.userToken(), !token.isEmpty, self.person() == person else {
                return composition.deliver(reader.end(), call: nil)
            }
            for try await chunk in try await fetcher.compose(ask, userToken: token) {
                let arrived = reader.push(chunk)
                composition.deliver(arrived, call: reader.call)
                if arrived.state != .live { return }
            }
        } catch {}
        composition.deliver(reader.end(), call: reader.call)
    }

    private func finish(_ composition: ScreenSurfaceComposition, _ key: ScreenSurfaceComposition.Key) {
        if running[key] === composition { running[key] = nil }
        guard composition.surface.state == .done, let call = composition.call else { return }
        become(person())
        guard archive.person == key.person else { return }
        archive.keep(.init(key: key.ask, screen: composition.screen, call: call, operations: composition.surface.operations))
        persist()
    }

    private func load() async {
        let task = loading ?? Task { archive = ScreenSurfaceArchive(data: await store.load()) }
        loading = task
        await task.value
    }

    private func become(_ person: String?) {
        guard archive.person != person else { return }
        let hadKept = !archive.kept.isEmpty
        archive = ScreenSurfaceArchive(person: person)
        if hadKept { persist() }
        cutOthers(than: person)
    }

    private func cutOthers(than person: String?) {
        for (key, composition) in running where key.person != person { composition.cut() }
    }

    private func persist() {
        guard !archive.kept.isEmpty else { return write { await $0.remove() } }
        let data = archive.data
        write { await $0.save(data) }
    }

    private func write(_ work: @escaping @Sendable (any ScreenSurfaceStore) async -> Void) {
        writing = Task { [store, before = writing] in
            await before?.value
            await work(store)
        }
    }

    private static func report(_ call: String, to fetcher: any ScreenSurfaceFetching) {
        Task {
            guard let token = await fetcher.userToken(), !token.isEmpty else { return }
            try? await fetcher.reportBad(call: call, userToken: token)
        }
    }

    func person() -> String? {
        guard let person = fetcher.person(), !person.isEmpty else { return nil }
        return person
    }
}

@MainActor
final class ScreenSurfaceFeed {
    let ask: ScreenSurfaceAsk
    let person: String?
    private(set) var surface = ScreenSurface(state: .live)
    private(set) var isOpen = true
    var call: String?
    var lookup: Task<Void, Never>?
    var limit: Task<Void, Never>?
    var onArrival: ((ScreenSurface) -> Void)?
    var onReport: ((String) -> Void)?
    var onStop: (() -> Void)?
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    init(ask: ScreenSurfaceAsk, person: String?) {
        self.ask = ask
        self.person = person
    }

    func receive(_ arrived: ScreenSurface) {
        guard isOpen else { return }
        surface = surface.adding(arrived)
        if arrived.state != .live { stop() }
        if arrived.state != .live || !arrived.operations.isEmpty { onArrival?(arrived) }
    }

    func stop() {
        guard isOpen else { return }
        isOpen = false
        limit?.cancel()
        let leave = onStop
        onStop = nil
        leave?()
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume(returning: surface.state == .done) }
    }

    func finished() async -> Bool {
        guard isOpen else { return surface.state == .done }
        return await withCheckedContinuation { waiters.append($0) }
    }

    func report() {
        if let call { onReport?(call) }
    }
}

@MainActor
final class ScreenSurfaceComposition {
    struct Key: Hashable {
        let person: String
        let ask: String
    }

    private struct Reader {
        weak var feed: ScreenSurfaceFeed?
    }

    let screen: String
    private(set) var surface = ScreenSurface(state: .live)
    private(set) var call: String?
    var onAbandoned: (() -> Void)?
    private var readers: [Reader] = []

    init(screen: String) {
        self.screen = screen
    }

    func join(_ feed: ScreenSurfaceFeed) {
        readers.append(Reader(feed: feed))
        feed.call = call
        feed.onStop = { [weak self, weak feed] in self?.leave(feed) }
        feed.receive(surface)
    }

    func deliver(_ arrived: ScreenSurface, call: String?) {
        self.call = call
        surface = surface.adding(arrived)
        for feed in readers.compactMap(\.feed) {
            feed.call = call
            feed.receive(arrived)
        }
        leave(nil)
    }

    func cut() {
        onAbandoned?()
        onAbandoned = nil
        deliver(ScreenSurface(state: .failed), call: call)
    }

    private func leave(_ feed: ScreenSurfaceFeed?) {
        readers.removeAll { $0.feed == nil || $0.feed === feed }
        guard readers.isEmpty, surface.state == .live else { return }
        onAbandoned?()
        onAbandoned = nil
    }
}
