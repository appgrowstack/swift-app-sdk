import Foundation
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

public protocol EntitlementServer: Sendable {
    func read() async -> ServerEntitlement?
    func send(_ asked: [StoreTransaction], person: String?, refreshing: [StoreTransaction]) async -> EntitlementSending
    var person: String? { get }
    var readsPurchases: Bool { get }
    func mergedPeople(from: Set<String>) async -> Set<String>
    var latest: EntitlementCache? { get }
    func changes() -> AsyncStream<Void>
    func forget()
}

extension EntitlementServer {
    public var person: String? { nil }
    public var readsPurchases: Bool { true }
    public func mergedPeople(from: Set<String>) async -> Set<String> { [] }
    public var latest: EntitlementCache? { nil }
    public func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    public func forget() {}
}

public struct EntitlementRecord: Sendable, Hashable, Codable {
    public var cache: EntitlementCache?
    public var unsent: [StoreTransaction]
    public var sentKey: String?
    public var lastStore: StoreEntitlement?
    public var app: AppEntitlementCache?
    public var ownership: PurchaseOwnership
    var held: HeldPurchase?

    public init(cache: EntitlementCache? = nil, unsent: [StoreTransaction] = [], sentKey: String? = nil, lastStore: StoreEntitlement? = nil,
                app: AppEntitlementCache? = nil, ownership: PurchaseOwnership = PurchaseOwnership()) {
        self.cache = cache
        self.unsent = unsent
        self.sentKey = sentKey
        self.lastStore = lastStore
        self.app = app
        self.ownership = ownership
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(cache: try? values.decode(EntitlementCache.self, forKey: .cache),
                  unsent: (try? values.decode([StoreTransaction].self, forKey: .unsent)) ?? [],
                  sentKey: try? values.decode(String.self, forKey: .sentKey),
                  lastStore: try? values.decode(StoreEntitlement.self, forKey: .lastStore),
                  app: try? values.decode(AppEntitlementCache.self, forKey: .app),
                  ownership: (try? values.decode(PurchaseOwnership.self, forKey: .ownership)) ?? PurchaseOwnership())
        held = try? values.decode(HeldPurchase.self, forKey: .held)
    }

    mutating func forgetAnswers() {
        cache = nil
        sentKey = nil
        lastStore = nil
        held = nil
        app = nil
    }
}

public protocol EntitlementStore: Sendable {
    var record: EntitlementRecord { get nonmutating set }
}

public final class MemoryEntitlementStore: EntitlementStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: EntitlementRecord

    public init(_ record: EntitlementRecord = EntitlementRecord()) {
        stored = record
    }

    public var record: EntitlementRecord {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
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
    public static let readyTimeout: Duration = .milliseconds(1500)
    public static let grace: TimeInterval = 3 * 86_400

    private enum Delivery {
        case none, undelivered, everything
    }

    private let purchasing: any StorePurchasing
    private let server: any EntitlementServer
    private let store: any EntitlementStore
    private let catalog: @Sendable () -> PurchaseCatalog
    private let overriding: (any EntitlementOverriding)?
    private let app: (any AppEntitlementReading)?
    private let grace: TimeInterval
    private let version: String
    private let now: @Sendable () -> Date
    private let track: @Sendable (PurchasesEvent) -> Void
    private let turn = EntitlementTurn()
    private let gate = PurchaseGate()

    private let lock = NSLock()
    private var answer = Entitlement.initial
    private var answered = false
    private var lastStoreAnswer: StoreEntitlement?
    private var streams: [UUID: AsyncStream<Entitlement>.Continuation] = [:]
    private var waiters: [UUID: CheckedContinuation<Entitlement?, Never>] = [:]
    private var listening: [Task<Void, Never>] = []
    private var personHasChanged = false
    private var postponed: [String: String] = [:]
    private var personChanges: AsyncStream<Void>.Continuation?
    private var dueAt: Date?
    private var forgotAnswers = false
    private var showsAnotherPerson = false
    private var forgetting = 0
    private var refunds: [String: StoreTransaction] = [:]
    private var acceptedNow: [StoreTransaction] = []
    private var alarm: Task<Void, Never>?
    private var ring: (@Sendable () -> Void)?
    private var wait: @Sendable (TimeInterval) async throws -> Void = EntitlementResolver.sleep

    public init(purchasing: any StorePurchasing, server: any EntitlementServer, store: any EntitlementStore = MemoryEntitlementStore(),
                catalog: @escaping @Sendable () -> PurchaseCatalog = { .empty }, overriding: (any EntitlementOverriding)? = nil,
                app: (any AppEntitlementReading)? = nil, grace: TimeInterval = EntitlementResolver.grace, appVersion: String = "",
                now: @escaping @Sendable () -> Date = { Date() }, track: @escaping @Sendable (PurchasesEvent) -> Void = { _ in }) {
        self.purchasing = purchasing
        self.server = server
        self.store = store
        self.catalog = catalog
        self.overriding = overriding
        self.app = app
        self.grace = grace
        version = [appVersion, PurchasesSDK.version].joined(separator: "/")
        self.now = now
        self.track = track
    }

    deinit {
        listening.forEach { $0.cancel() }
        streams.values.forEach { $0.finish() }
        personChanges?.finish()
        alarm?.cancel()
    }

    public var current: Entitlement {
        lock.withLock { answer }
    }

    public var storeAnswer: StoreEntitlement? {
        lock.withLock { lastStoreAnswer }
    }

    public var cachedAt: Date? {
        store.record.cache?.readAt
    }

    public var updates: AsyncStream<Entitlement> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Entitlement>.makeStream(bufferingPolicy: .bufferingNewest(8))
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.streams.removeValue(forKey: id) } }
        lock.withLock { streams[id] = continuation }
        return stream
    }

    package var isPurchasing: Bool { gate.isBusy }

    package var nextCheck: Date? {
        lock.withLock { dueAt }
    }

    public func start(foregrounds: AsyncStream<Void> = EntitlementResolver.foregroundNotifications()) {
        start(foregrounds: foregrounds, wait: Self.sleep)
    }

    package func start(foregrounds: AsyncStream<Void>, wait: @escaping @Sendable (TimeInterval) async throws -> Void) {
        let updates = purchasing.transactionUpdates()
        let changes = server.changes()
        let (persons, personContinuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let (rings, ringContinuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        lock.withLock {
            personChanges = personContinuation
            self.wait = wait
            ring = { ringContinuation.yield() }
        }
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
            Task { [weak self] in
                for await _ in persons {
                    guard let self else { return }
                    _ = await self.foreground()
                }
            },
            Task { [weak self] in
                for await _ in rings {
                    guard let self else { return }
                    await self.check()
                }
            },
        ]
        lock.withLock { listening += tasks }
    }

    public func stop() {
        let tasks = lock.withLock {
            let tasks = listening
            listening = []
            alarm?.cancel()
            alarm = nil
            ring = nil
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
        await turn.run { await self.resolve(force: false, delivery: .everything) }
    }

    @discardableResult
    public func refresh(force: Bool = false) async -> Entitlement {
        await turn.run { await self.resolve(force: force, delivery: .undelivered) }
    }

    package func check() async {
        await turn.run {
            guard let due = self.nextCheck else { return }
            guard due <= self.now() else { return self.schedule(due) }
            _ = await self.resolve(force: true, delivery: .undelivered)
        }
    }

    private func schedule(_ due: Date?) {
        lock.withLock {
            dueAt = due
            alarm?.cancel()
            alarm = nil
            guard let due, let ring else { return }
            alarm = Task { [now, wait] in
                while case let left = due.timeIntervalSince(now()), left > 0 {
                    guard (try? await wait(min(left, EntitlementDeadline.longestWait))) != nil else { return }
                }
                if !Task.isCancelled { ring() }
            }
        }
    }

    private static let sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    @discardableResult
    public func record(_ transactions: [StoreTransaction]) async -> Entitlement {
        await record(transactions, isAsked: false)
    }

    private func recordBought(_ transaction: StoreTransaction, wasPremium: Bool) async {
        guard !wasPremium, lock.withLock({ !listening.isEmpty }) else {
            _ = await record([transaction], isAsked: true)
            return
        }
        let updates = updates
        let (ends, continuation) = AsyncStream<Void>.makeStream()
        Task {
            _ = await self.record([transaction], isAsked: true)
            continuation.finish()
        }
        let premium = Task {
            if !self.current.isPremium {
                for await answer in updates where answer.isPremium { break }
            }
            continuation.finish()
        }
        for await _ in ends {}
        premium.cancel()
    }

    private func record(_ arrived: [StoreTransaction], isAsked: Bool) async -> Entitlement {
        await turn.run {
            self.followPerson()
            let products = self.catalog()
            let ownership = self.store.record.ownership
            let transactions = arrived.filter { transaction in
                guard products.isConsumable(transaction) else { return true }
                return !ownership.waitsForAnotherPerson(transaction) && !(isAsked && ownership.hasAccepted(transaction))
            }
            let account = await self.account(of: transactions)
            self.save { record in
                if isAsked { record.ownership.ask(transactions) }
                record.unsent = Self.merged(record.unsent + transactions.filter { isAsked || !record.ownership.isBlocked($0) })
                if let account { record.ownership.bought(account.transactions, accountID: account.id) }
            }
            self.lock.withLock {
                transactions.forEach { self.postponed[$0.key] = nil }
                transactions.forEach { self.refunds[$0.originalID] = $0.revokedAt == nil ? nil : $0 }
            }
            for transaction in transactions where !products.isConsumable(transaction) { await self.purchasing.finish(transaction) }
            return await self.resolve(force: isAsked && transactions.isEmpty, delivery: .undelivered)
        }
    }

    private func account(of transactions: [StoreTransaction]) async -> (id: String, transactions: [StoreTransaction])? {
        let products = catalog()
        let leavingTheStore = transactions.filter { products.isPass($0) || products.isConsumable($0) }
        guard store.record.ownership.person == nil, !leavingTheStore.isEmpty, let id = await purchasing.accountID() else { return nil }
        return (id, leavingTheStore)
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption? = nil) async -> PurchaseOutcome {
        await gate.buy {
            if package.plan == .consumable {
                if await self.isStillKept(package.productID) { await self.foreground() }
                if await self.isStillOwned(package.productID) { return .failed(.alreadyOwned) }
            }
            let wasPremium = self.current.isPremium
            let outcome = await self.purchasing.purchase(package, option: option)
            switch outcome {
            case .purchased(let transaction): await self.recordBought(transaction, wasPremium: wasPremium)
            case .pending: await self.refresh(force: true)
            case .cancelled, .failed: break
            }
            return outcome
        }
    }

    private func isStillKept(_ productID: String) async -> Bool {
        if store.record.unsent.contains(where: { $0.productID == productID }) { return true }
        return await isStillOwned(productID)
    }

    private func isStillOwned(_ productID: String) async -> Bool {
        let owned = await purchasing.currentTransactions() + purchasing.unfinishedTransactions()
        return owned.contains { $0.productID == productID }
    }

    public func restore() async -> RestoreOutcome {
        let outcome = await confirmed(await purchasing.restore())
        track(.purchaseRestored(outcome))
        return outcome
    }

    private func confirmed(_ outcome: RestoreOutcome) async -> RestoreOutcome {
        switch outcome {
        case .restored(let transactions):
            let answer = transactions.isEmpty ? await refresh(force: true) : await record(transactions, isAsked: true)
            if answer.isPremium { return outcome }
            return isUnconfirmed(transactions) ? .failed(.network) : .nothingToRestore
        case .nothingToRestore:
            let owned = await purchasing.currentTransactions()
            if !owned.isEmpty { return await confirmed(.restored(owned)) }
            await refresh(force: true)
            return outcome
        case .failed:
            return outcome
        }
    }

    private func isUnconfirmed(_ transactions: [StoreTransaction]) -> Bool {
        let asked = Set(transactions.map(\.key))
        let postponed = lock.withLock { postponed }
        return store.record.unsent.contains { transaction in
            guard asked.isEmpty || asked.contains(transaction.key) else { return false }
            return postponed[transaction.key].map { $0 == PostponedTransaction.storeUnavailable } ?? true
        }
    }

    public func personChanged() {
        let changes = lock.withLock {
            personHasChanged = true
            return personChanges
        }
        changes?.yield()
    }

    public func forget() async {
        lock.withLock { forgetting += 1 }
        defer { lock.withLock { forgetting -= 1 } }
        returnToInitial()
        await turn.run {
            self.lock.withLock { self.forgotAnswers = true }
            self.server.forget()
            self.save {
                $0.forgetAnswers()
                $0.unsent = []
                $0.ownership.forgetPurchases()
            }
            self.schedule(nil)
            self.returnToInitial()
        }
    }

    private func returnToInitial() {
        let (previous, continuations) = lock.withLock {
            let previous = answer
            answer = .initial
            answered = false
            lastStoreAnswer = nil
            return (previous, Array(streams.values))
        }
        report(from: previous, to: .initial, continuations)
    }

    private func followPerson() {
        let told = lock.withLock {
            defer { personHasChanged = false }
            return personHasChanged
        }
        let person = server.person
        let before = store.record.ownership.person
        let sendsUnlinked = !server.readsPurchases
        let isAnotherPerson = before != nil && before != person
        let forgetsAnswers = told || isAnotherPerson
        if isAnotherPerson { lock.withLock { showsAnotherPerson = true } }
        if forgetsAnswers {
            lock.withLock { forgotAnswers = true }
            server.forget()
        }
        save { record in
            if forgetsAnswers { record.forgetAnswers() }
            if told || before != person { record.sentKey = nil }
            let unsent = record.ownership.become(person, unsent: record.unsent)
            record.unsent = Self.merged(unsent + record.ownership.retry(version, sendsUnlinked: sendsUnlinked))
        }
    }

    private func save(_ change: (inout EntitlementRecord) -> Void) {
        let before = store.record
        var record = before
        change(&record)
        if record != before { store.record = record }
    }

    private func joinMerged() async {
        guard let person = store.record.ownership.person, !store.record.ownership.waiting.isEmpty else { return }
        let merged = await server.mergedPeople(from: Set(store.record.ownership.waiting.keys))
        guard !merged.isEmpty, server.person == person else { return }
        save { $0.unsent = Self.merged($0.ownership.join(merged) + $0.unsent) }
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

    private static let separator = "|"

    public static func sentKey(_ transactions: [StoreTransaction]) -> String {
        transactions.map(\.key).sorted().joined(separator: separator)
    }

    public static func merged(_ transactions: [StoreTransaction]) -> [StoreTransaction] {
        var order: [String] = []
        var latest: [String: StoreTransaction] = [:]
        for transaction in transactions {
            let key = transaction.key
            order.removeAll { $0 == key }
            order.append(key)
            latest[key] = transaction
        }
        return order.compactMap { latest[$0] }
    }

    private func keepLinked(_ transactions: [StoreTransaction]) {
        guard !transactions.isEmpty, store.record.sentKey == Self.sentKey(transactions), store.record.ownership.person != nil else { return }
        let known = Set(store.record.ownership.linked)
        let unsent = Set(store.record.unsent.map(\.key))
        let missing = transactions.filter { !known.contains($0.purchaseID) && !unsent.contains($0.key) }
        if !missing.isEmpty { save { $0.ownership.accept(missing) } }
    }

    private func undelivered() -> [StoreTransaction] {
        let postponed = lock.withLock { postponed }
        return store.record.unsent.filter { postponed[$0.key] == nil }
    }

    private func deliver(_ delivery: Delivery, owned: [StoreTransaction], remembered: [StoreTransaction], needsAnswer: Bool, readSeesOwned: Bool) async -> Bool {
        let key = Self.sentKey(owned)
        let isNew = delivery == .everything && !owned.isEmpty && key != store.record.sentKey
        let waiting = delivery == .everything ? store.record.unsent : undelivered()
        let asksAgain = needsAnswer && !readSeesOwned && !(owned.isEmpty && remembered.isEmpty)
        if delivery == .everything, !isNew { keepLinked(owned) }
        guard isNew || asksAgain || !waiting.isEmpty else { return false }
        if readSeesOwned {
            return await send(waiting + (isNew ? owned : []), taken: [], marking: isNew ? owned : [], readSeesOwned: true)
        }
        let sentKeys = Set((store.record.sentKey ?? "").components(separatedBy: Self.separator))
        let sent = owned.filter { sentKeys.contains($0.key) }
        let fresh = owned.filter { !sentKeys.contains($0.key) }
        return await send(store.record.unsent + fresh, taken: remembered + sent, marking: owned, readSeesOwned: false)
    }

    private func sentKey(of owned: [StoreTransaction], in record: EntitlementRecord) -> String? {
        let postponed = lock.withLock { postponed }
        let left = Set(record.unsent.map(\.key).filter { postponed[$0] == nil })
        let received = owned.filter { !record.ownership.isBlocked($0) }
        return received.isEmpty || received.contains { left.contains($0.key) } ? record.sentKey : Self.sentKey(received)
    }

    private func send(_ transactions: [StoreTransaction], taken: [StoreTransaction], marking owned: [StoreTransaction], readSeesOwned: Bool) async -> Bool {
        let inOrder = Self.merged(store.record.unsent + transactions)
        let fresh = Self.merged(transactions)
        let freshKeys = Set(fresh.map(\.key))
        let known = Self.merged(taken).filter { !freshKeys.contains($0.key) }
        let all = fresh + known
        save { $0.unsent = inOrder }
        let ownership = store.record.ownership
        let sending = await server.send(all.filter(ownership.isAsked), person: ownership.person, refreshing: all.filter { !ownership.isAsked($0) })
        let later = sending.postponed.map(\.transaction)
        let sent = Set(all.map(\.key))
        let left = Set((sending.unsent + later).map(\.key))
        lock.withLock {
            all.forEach { postponed[$0.key] = nil }
            sending.postponed.forEach { postponed[$0.transaction.key] = $0.reason }
        }
        let refused = left.union(sending.rejected.map(\.transaction.key))
        let accepted = all.filter { !refused.contains($0.key) }
        lock.withLock { acceptedNow = accepted }
        let alreadyRejected = store.record.ownership.rejected
        let cache = sending.answer.map { answer in
            readSeesOwned
                ? server.latest ?? EntitlementCache(entitlement: answer, readAt: now())
                : EntitlementCache(entitlement: lasting(answer, without: later), readAt: now())
        }
        save { record in
            record.unsent = inOrder.filter { !sent.contains($0.key) || left.contains($0.key) }
            if !accepted.isEmpty { record.ownership.accept(accepted) }
            record.ownership.reject(sending.rejected, version: version)
            record.sentKey = sentKey(of: owned, in: record)
            if let cache { record.cache = cache }
        }
        sending.rejected.filter { alreadyRejected[$0.transaction.key] == nil }.forEach { track(.purchaseRejected($0)) }
        return cache != nil
    }

    private func lasting(_ answer: ServerEntitlement, without postponed: [StoreTransaction]) -> ServerEntitlement {
        guard !answer.active, let known = store.record.cache?.entitlement, known.active, !known.hasEnded(at: now()),
              postponed.contains(where: { $0.productID == known.productID }) else { return answer }
        return known
    }

    private func adoptChange() async {
        await turn.run {
            guard let latest = self.server.latest, latest != self.store.record.cache else { return }
            _ = await self.resolve(force: false, delivery: .none)
        }
    }

    private func isBelieved(_ read: ServerEntitlement, readSeesOwned: Bool) -> Bool {
        if readSeesOwned { return true }
        let isPremium = store.record.cache.map { $0.entitlement.active && !$0.entitlement.hasEnded(at: now()) } ?? false
        return read.active && !isPremium
    }

    private func answerEarly(_ storeOnly: StoreEntitlement?, override: EntitlementOverride?) {
        let person = server.person
        let (replacesAnswer, hasChanged, showsPremium) = lock.withLock {
            defer { showsAnotherPerson = false }
            return (showsAnotherPerson, personHasChanged, answered && answer.isPremium)
        }
        guard !hasChanged, person == store.record.ownership.person else {
            if replacesAnswer { returnToInitial() }
            return
        }
        guard replacesAnswer || !showsPremium else { return }
        let now = now()
        let known = store.record.cache?.entitlement
        let believed = override == nil && known?.state == .revoked ? nil : storeOnly
        let decided = decide(at: now, override: override, fetched: nil, storeOnly: believed, force: false, refunded: nil).answer
        guard override == nil else {
            publish(decided)
            return
        }
        let early = EntitlementRules.granted(decided, by: app == nil ? nil : store.record.app?.grant, now: now)
        let lasts = believed != nil || known.map { $0.active && !$0.hasEnded(at: now) } == true
        let isFirst = replacesAnswer || lock.withLock { !answered }
        if early.isPremium && (early.state == .active || (isFirst && lasts)) {
            publish(early)
        } else if replacesAnswer {
            returnToInitial()
        }
    }

    private func decide(at: Date, override: EntitlementOverride?, fetched: ServerEntitlement?, storeOnly: StoreEntitlement?, force: Bool,
                        refunded: HeldPurchase?) -> EntitlementResolution {
        let products = catalog()
        let known = fetched.map { EntitlementCache(entitlement: $0, readAt: at) } ?? store.record.cache
        let cache = store.record.cache.flatMap { refunded?.isSamePeriod(as: $0.entitlement) == true && $0.entitlement.hasEnded(at: at) ? nil : $0 }
        let resolution = EntitlementRules.resolve(now: at, override: override, overrideReadable: override != nil, cache: cache, server: fetched,
                                        store: storeOnly, plan: { products.plan(productID: $0, basePlan: $1) }, forceRead: force,
                                        grace: grace, lastStore: store.record.lastStore.flatMap { last in
            refunded?.productID != last.productID && mayHaveRenewed(last, known: known) ? last : nil
        })
        guard override == nil, !resolution.answer.isPremium, resolution.answer.state == .none, let productID = refunded?.productID else { return resolution }
        let answer = Entitlement(isPremium: false, state: .revoked, productID: productID, plan: products.plan(productID: productID, basePlan: nil), source: .local,
                                 checkedAt: resolution.answer.checkedAt)
        return EntitlementResolution(answer: answer, readsServer: resolution.readsServer, writesCache: resolution.writesCache)
    }

    private func mayHaveRenewed(_ last: StoreEntitlement, known: EntitlementCache?) -> Bool {
        guard let known, let end = last.end else { return true }
        let answer = known.entitlement
        if answer.state == .revoked || answer.state == .expired || (answer.productID == last.productID && answer.willRenew == false) { return false }
        return known.readAt < end || store.record.unsent.contains { $0.productID == last.productID }
    }

    private func refundedPurchase(now: Date) async -> HeldPurchase? {
        let record = store.record
        guard let held = record.held, let purchase = held.onlyID else { return nil }
        let server = record.cache.map(\.entitlement).flatMap { $0.active && $0.source != .grant ? $0 : nil }
        let ends = [
            record.lastStore.map { ($0.productID, $0.expiresAt, $0.end) },
            server.map { ($0.productID ?? "", $0.expiresAt, $0.graceUntil ?? $0.expiresAt) },
        ].compactMap(\.self)
        let isInGrace = ends.contains { product, expiresAt, end in
            guard let expiresAt, let end else { return false }
            return product == held.productID && held.ends(at: expiresAt) && end <= now && now < end.addingTimeInterval(grace)
        }
        guard isInGrace else { return nil }
        let latest = await purchasing.latestTransaction(productID: held.productID)
        let told = lock.withLock { refunds[purchase] }
        let known = ([latest, told].compactMap(\.self) + record.unsent).filter { $0.productID == held.productID && $0.originalID == purchase }
        let newest = known.max { ($0.purchasedAt, $0.revokedAt == nil ? 0 : 1) < ($1.purchasedAt, $1.revokedAt == nil ? 0 : 1) }
        guard let newest, newest.revokedAt != nil, let end = newest.expiresAt, held.ends(at: end) else { return nil }
        return held
    }

    private func hold(_ current: StoreEntitlement?, owned: [StoreTransaction], now: Date) {
        guard let current, let expiresAt = current.expiresAt else { return }
        let ids = Set(owned.filter { $0.productID == current.productID && $0.isActive(at: now) }.map(\.originalID))
        save { $0.held = HeldPurchase(productID: current.productID, expiresAt: expiresAt, originalIDs: ids) }
    }

    private func resolve(force: Bool, delivery: Delivery) async -> Entitlement {
        followPerson()
        let override = overriding?.entitlementOverride()
        let storeOnly = await purchasing.storeEntitlement()
        lock.withLock { lastStoreAnswer = storeOnly }
        keep(storeOnly, now: now())
        answerEarly(storeOnly, override: override)
        if delivery == .everything { await joinMerged() }
        let returned = await purchasing.currentTransactions()
        hold(storeOnly, owned: returned, now: now())
        let products = catalog()
        save { $0.ownership.forgetEnded(owned: returned, catalog: products, now: now()) }
        let ownership = store.record.ownership
        let accountID = ownership.asksAccount(owned: returned, catalog: products) ? await purchasing.accountID() : nil
        var remembered = ownership.usedUp(owned: returned, catalog: products, now: now(), accountID: accountID)
        let unfinished = products.sellsConsumables ? await purchasing.unfinishedTransactions() : []
        let consumables = Self.merged(returned + unfinished).filter(products.isConsumable)
        let owned = returned.filter { !ownership.isBlocked($0) && !products.isConsumable($0) }
        if store.record.ownership.person != nil, !remembered.isEmpty {
            save { record in
                record.ownership.claim(remembered)
                record.unsent = Self.merged(record.unsent + remembered)
            }
            remembered = []
        }
        keepUndelivered(consumables)
        let readSeesOwned = (owned.isEmpty && remembered.isEmpty) || (server.readsPurchases && owned.allSatisfy { products.owns($0.productID) })
        if let latest = server.latest, latest != store.record.cache, isBelieved(latest.entitlement, readSeesOwned: readSeesOwned) { save { $0.cache = latest } }
        let readsServer = delivery != .none
        let isOld = store.record.cache.map { !EntitlementRules.isFresh($0, now: now()) } ?? true
        let needsAnswer = readsServer && override == nil && (force || isOld)
        let answered = readsServer ? await deliver(delivery, owned: owned, remembered: remembered, needsAnswer: needsAnswer, readSeesOwned: readSeesOwned) : false
        await finishAccepted(consumables, catalog: products)
        var fetched: ServerEntitlement?
        if needsAnswer, !answered, let read = await server.read(), isBelieved(read, readSeesOwned: readSeesOwned) { fetched = read }
        let at = now()
        var resolution = decide(at: at, override: override, fetched: fetched, storeOnly: storeOnly, force: force && !answered, refunded: nil)
        if override == nil, resolution.answer.state == .grace {
            if let refunded = await refundedPurchase(now: at) {
                resolution = decide(at: at, override: nil, fetched: fetched, storeOnly: storeOnly, force: force && !answered, refunded: refunded)
            }
        }
        if resolution.writesCache, let fetched { save { $0.cache = server.latest ?? EntitlementCache(entitlement: fetched, readAt: at) } }
        let answer = override == nil ? await withApp(resolution.answer, force: force, reads: readsServer, now: at) : resolution.answer
        return settle(answer, storeOnly: storeOnly, now: at)
    }

    private func keepUndelivered(_ consumables: [StoreTransaction]) {
        let ownership = store.record.ownership
        let kept = Set(store.record.unsent.map(\.key))
        let undelivered = consumables.filter { !kept.contains($0.key) && !ownership.isBlocked($0) && !ownership.hasAccepted($0) && !ownership.waitsForAnotherPerson($0) }
        if !undelivered.isEmpty { save { $0.unsent = Self.merged($0.unsent + undelivered) } }
    }

    private func finishAccepted(_ consumables: [StoreTransaction], catalog: PurchaseCatalog) async {
        let ownership = store.record.ownership
        let left = Set(store.record.unsent.map(\.key))
        let known = consumables.filter { !left.contains($0.key) && (ownership.hasAccepted($0) || ownership.isRefusedForGood($0)) }
        let accepted = lock.withLock {
            defer { acceptedNow = [] }
            return acceptedNow
        }
        for transaction in Self.merged(known + accepted.filter(catalog.isConsumable)) { await purchasing.finish(transaction) }
    }

    private func settle(_ answer: Entitlement, storeOnly: StoreEntitlement?, now: Date) -> Entitlement {
        let previous = current
        let isSamePerson = lock.withLock {
            defer { forgotAnswers = false }
            return !forgotAnswers
        }
        let awaited = isSamePerson ? EntitlementDeadline.awaitedRenewal(from: previous, to: answer, now: now) : nil
        if let settled = awaited?.addingTimeInterval(EntitlementDeadline.settle), now < settled {
            schedule(settled)
            return previous
        }
        guard publish(answer) else { return current }
        if answer.isPremium {
            schedule(EntitlementDeadline.next(after: answer, record: store.record, store: storeOnly, grace: grace, now: now))
        } else if awaited != nil {
            schedule(now.addingTimeInterval(EntitlementRules.cacheFreshFor))
        } else if answer.isRefundOnDevice {
            let planned = nextCheck.flatMap { previous.isRefundOnDevice && $0 > now ? $0 : nil }
            schedule(planned ?? now.addingTimeInterval(previous.isRefundOnDevice ? EntitlementRules.cacheFreshFor : EntitlementDeadline.settle))
        } else {
            let keepsCheck = isSamePerson && !previous.isPremium && EntitlementDeadline.mayRenew(answer)
            schedule(nextCheck.flatMap { keepsCheck && $0 > now ? $0 : nil })
        }
        return answer
    }

    private func keep(_ current: StoreEntitlement?, now: Date) {
        if let current {
            save { $0.lastStore = current.expiresAt == nil ? nil : current }
        } else if let end = store.record.lastStore?.end, end > now {
            save { $0.lastStore = nil }
        }
    }

    private func withApp(_ answer: Entitlement, force: Bool, reads: Bool, now: Date) async -> Entitlement {
        guard let app, !answer.isPremium || answer.state == .grace else { return answer }
        let fresh = !force && store.record.app.map { EntitlementRules.isFresh($0.readAt, now: now) } == true
        if reads, !fresh {
            switch await app.appEntitlement() {
            case .granted(let reason, let until):
                save { $0.app = AppEntitlementCache(grant: EntitlementGrant(kind: .app, reason: reason, until: until, by: nil), readAt: now) }
            case .none:
                save { $0.app = AppEntitlementCache(grant: nil, readAt: now) }
            case .unavailable:
                break
            }
        }
        return EntitlementRules.granted(answer, by: store.record.app?.grant, now: now)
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

    @discardableResult
    private func publish(_ next: Entitlement) -> Bool {
        let published: (Entitlement, [AsyncStream<Entitlement>.Continuation], [UUID: CheckedContinuation<Entitlement?, Never>])? = lock.withLock {
            guard forgetting == 0 else { return nil }
            let previous = answer
            answer = next
            answered = true
            let ready = waiters
            waiters = [:]
            return (previous, Array(streams.values), ready)
        }
        guard let (previous, continuations, ready) = published else { return false }
        ready.values.forEach { $0.resume(returning: next) }
        report(from: previous, to: next, continuations)
        return true
    }

    private func report(from previous: Entitlement, to next: Entitlement, _ continuations: [AsyncStream<Entitlement>.Continuation]) {
        guard previous.isPremium != next.isPremium || previous.state != next.state || previous.source != next.source
            || previous.productID != next.productID else { return }
        continuations.forEach { $0.yield(next) }
        track(.entitlementChanged(from: previous, to: next))
    }
}
