import Foundation
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

public protocol EntitlementServer: Sendable {
    func read() async -> ServerEntitlement?
    func send(_ transactions: [StoreTransaction]) async -> ServerEntitlement?
    var latest: EntitlementCache? { get }
    func changes() -> AsyncStream<Void>
    func forget()
}

extension EntitlementServer {
    public var latest: EntitlementCache? { nil }
    public func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    public func forget() {}
}

public protocol EntitlementStore: Sendable {
    var cache: EntitlementCache? { get nonmutating set }
    var unsent: [StoreTransaction] { get nonmutating set }
    var sentKey: String? { get nonmutating set }
}

public final class MemoryEntitlementStore: EntitlementStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storedCache: EntitlementCache?
    private var storedUnsent: [StoreTransaction]
    private var storedSentKey: String?

    public init(cache: EntitlementCache? = nil, unsent: [StoreTransaction] = [], sentKey: String? = nil) {
        storedCache = cache
        storedUnsent = unsent
        storedSentKey = sentKey
    }

    public var cache: EntitlementCache? {
        get { lock.withLock { storedCache } }
        set { lock.withLock { storedCache = newValue } }
    }

    public var unsent: [StoreTransaction] {
        get { lock.withLock { storedUnsent } }
        set { lock.withLock { storedUnsent = newValue } }
    }

    public var sentKey: String? {
        get { lock.withLock { storedSentKey } }
        set { lock.withLock { storedSentKey = newValue } }
    }
}

actor EntitlementTurn {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ body: @Sendable () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
        let result = await body()
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        return result
    }
}

public final class EntitlementResolver: @unchecked Sendable {
    public static let unsentLimit = 50
    public static let readyTimeout: Duration = .milliseconds(1500)

    private let purchasing: any StorePurchasing
    private let server: any EntitlementServer
    private let store: any EntitlementStore
    private let catalog: @Sendable () -> PurchaseCatalog
    private let overriding: (any EntitlementOverriding)?
    private let now: @Sendable () -> Date
    private let track: @Sendable (PurchasesEvent) -> Void
    private let turn = EntitlementTurn()

    private let lock = NSLock()
    private var answer = Entitlement.initial
    private var answered = false
    private var lastStoreAnswer: StoreEntitlement?
    private var streams: [UUID: AsyncStream<Entitlement>.Continuation] = [:]
    private var waiters: [UUID: CheckedContinuation<Entitlement?, Never>] = [:]
    private var listening: [Task<Void, Never>] = []

    public init(purchasing: any StorePurchasing, server: any EntitlementServer, store: any EntitlementStore = MemoryEntitlementStore(),
                catalog: @escaping @Sendable () -> PurchaseCatalog = { .empty }, overriding: (any EntitlementOverriding)? = nil,
                now: @escaping @Sendable () -> Date = { Date() }, track: @escaping @Sendable (PurchasesEvent) -> Void = { _ in }) {
        self.purchasing = purchasing
        self.server = server
        self.store = store
        self.catalog = catalog
        self.overriding = overriding
        self.now = now
        self.track = track
    }

    deinit {
        listening.forEach { $0.cancel() }
        streams.values.forEach { $0.finish() }
    }

    public var current: Entitlement {
        lock.withLock { answer }
    }

    public var storeAnswer: StoreEntitlement? {
        lock.withLock { lastStoreAnswer }
    }

    public var cachedAt: Date? {
        store.cache?.readAt
    }

    public var updates: AsyncStream<Entitlement> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Entitlement>.makeStream(bufferingPolicy: .bufferingNewest(8))
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.streams.removeValue(forKey: id) } }
        lock.withLock { streams[id] = continuation }
        return stream
    }

    public func start(foregrounds: AsyncStream<Void> = EntitlementResolver.foregroundNotifications()) {
        let updates = purchasing.transactionUpdates()
        let changes = server.changes()
        let tasks = [
            Task { [weak self] in
                _ = await self?.foreground()
            },
            Task { [weak self] in
                for await transaction in updates {
                    guard let self else { return }
                    _ = await self.record([transaction])
                }
            },
            Task { [weak self] in
                for await _ in foregrounds {
                    guard let self else { return }
                    _ = await self.foreground()
                }
            },
            Task { [weak self] in
                for await _ in changes {
                    guard let self else { return }
                    await self.adoptChange()
                }
            },
        ]
        lock.withLock { listening += tasks }
    }

    public func stop() {
        let tasks = lock.withLock {
            let tasks = listening
            listening = []
            return tasks
        }
        tasks.forEach { $0.cancel() }
    }

    public func ready(timeout: Duration = EntitlementResolver.readyTimeout) async -> Entitlement? {
        if let settled = lock.withLock({ answered ? answer : nil }) { return settled }
        let id = UUID()
        return await withTaskGroup(of: Entitlement?.self) { group in
            group.addTask { await self.waitForAnswer(id) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    @discardableResult
    public func foreground() async -> Entitlement {
        await sync()
        return await refresh()
    }

    @discardableResult
    public func refresh(force: Bool = false) async -> Entitlement {
        await turn.run { await self.resolve(force: force, flush: true) }
    }

    @discardableResult
    public func record(_ transactions: [StoreTransaction]) async -> Entitlement {
        await turn.run {
            _ = await self.send(transactions)
            return await self.resolve(force: false, flush: false)
        }
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption? = nil) async -> PurchaseOutcome {
        let outcome = await purchasing.purchase(package, option: option)
        switch outcome {
        case .purchased(let transaction): await record([transaction])
        case .pending: await refresh(force: true)
        case .cancelled, .failed: break
        }
        return outcome
    }

    public func restore() async -> RestoreOutcome {
        let outcome = await purchasing.restore()
        switch outcome {
        case .restored(let transactions) where transactions.isEmpty: await refresh(force: true)
        case .restored(let transactions): await record(transactions)
        case .nothingToRestore: await refresh(force: true)
        case .failed: break
        }
        track(.purchaseRestored(outcome))
        return outcome
    }

    public func forget() async {
        await turn.run {
            self.store.cache = nil
            self.store.unsent = []
            self.store.sentKey = nil
            self.server.forget()
        }
    }

    public static func foregroundNotifications() -> AsyncStream<Void> {
        #if canImport(UIKit) && !os(watchOS)
        AsyncStream { continuation in
            let task = Task { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        #else
        AsyncStream { $0.finish() }
        #endif
    }

    public static func sentKey(_ transactions: [StoreTransaction]) -> String {
        transactions.map(key).sorted().joined(separator: "|")
    }

    public static func merged(_ transactions: [StoreTransaction]) -> [StoreTransaction] {
        var order: [String] = []
        var latest: [String: StoreTransaction] = [:]
        for transaction in transactions {
            let key = key(transaction)
            order.removeAll { $0 == key }
            order.append(key)
            latest[key] = transaction
        }
        return order.compactMap { latest[$0] }.suffix(unsentLimit).map { $0 }
    }

    private static func key(_ transaction: StoreTransaction) -> String {
        "\(transaction.store.rawValue):\(transaction.productID):\(transaction.originalID)"
    }

    private func sync() async {
        let transactions = await purchasing.currentTransactions()
        let key = Self.sentKey(transactions)
        if transactions.isEmpty || key == store.sentKey {
            if !store.unsent.isEmpty { _ = await turn.run { await self.send([]) } }
            return
        }
        await turn.run {
            if await self.send(transactions) { self.store.sentKey = key }
        }
    }

    private func send(_ transactions: [StoreTransaction]) async -> Bool {
        let all = Self.merged(store.unsent + transactions)
        if all.isEmpty { return true }
        guard let answer = await server.send(all) else {
            store.unsent = all
            return false
        }
        store.unsent = []
        store.cache = server.latest ?? EntitlementCache(entitlement: answer, readAt: now())
        return true
    }

    private func adoptChange() async {
        await turn.run {
            guard let latest = self.server.latest, latest != self.store.cache else { return }
            _ = await self.resolve(force: false, flush: false, readsServer: false)
        }
    }

    private func resolve(force: Bool, flush: Bool, readsServer: Bool = true) async -> Entitlement {
        if flush, !store.unsent.isEmpty { _ = await send([]) }
        let override = overriding?.entitlementOverride()
        let storeOnly = await purchasing.storeEntitlement()
        lock.withLock { lastStoreAnswer = storeOnly }
        if let latest = server.latest, latest != store.cache { store.cache = latest }
        let cache = store.cache
        let at = now()
        let needsServer = readsServer && override == nil && (force || cache.map { at.timeIntervalSince($0.readAt) > EntitlementRules.cacheFreshFor } ?? true)
        let fetched = needsServer ? await server.read() : nil
        let products = catalog()
        let resolution = EntitlementRules.resolve(now: at, override: override, overrideReadable: override != nil, cache: cache, server: fetched,
                                                  store: storeOnly, plan: { products.plan(productID: $0, basePlan: $1) }, forceRead: force)
        if resolution.writesCache, let fetched { store.cache = server.latest ?? EntitlementCache(entitlement: fetched, readAt: at) }
        publish(resolution.answer)
        return resolution.answer
    }

    private func waitForAnswer(_ id: UUID) async -> Entitlement? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Entitlement?, Never>) in
                let settled: Entitlement?? = lock.withLock {
                    if answered { return .some(answer) }
                    if Task.isCancelled { return .some(nil) }
                    waiters[id] = continuation
                    return .none
                }
                if let settled { continuation.resume(returning: settled) }
            }
        } onCancel: {
            let waiter = lock.withLock { waiters.removeValue(forKey: id) }
            waiter?.resume(returning: nil)
        }
    }

    private func publish(_ next: Entitlement) {
        let (previous, continuations, ready) = lock.withLock {
            let previous = answer
            answer = next
            answered = true
            let ready = waiters
            waiters = [:]
            return (previous, Array(streams.values), ready)
        }
        ready.values.forEach { $0.resume(returning: next) }
        guard previous.isPremium != next.isPremium || previous.state != next.state || previous.source != next.source
            || previous.productID != next.productID else { return }
        continuations.forEach { $0.yield(next) }
        track(.entitlementChanged(from: previous, to: next))
    }
}
