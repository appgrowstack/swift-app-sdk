import Foundation
import PurchasesCore

public enum OfferWindowStartAnswer: Sendable, Hashable {
    case window(OfferWindow)
    case noPerson
    case failed
}

public protocol OfferWindowServer: Sendable {
    func start(_ offerID: String, startedAt: Date) async -> OfferWindowStartAnswer
    func list() async -> [OfferWindow]?
    func use(_ offerID: String, purchase: OfferWindowPurchase, purchasedAt: Date) async -> OfferWindow?
    func clear() async -> Bool
    var latest: [OfferWindow]? { get }
    func forget()
}

extension OfferWindowServer {
    public var latest: [OfferWindow]? { nil }
    public func forget() {}
}

public struct NoOfferWindowServer: OfferWindowServer {
    public init() {}
    public func start(_ offerID: String, startedAt: Date) async -> OfferWindowStartAnswer { .failed }
    public func list() async -> [OfferWindow]? { nil }
    public func use(_ offerID: String, purchase: OfferWindowPurchase, purchasedAt: Date) async -> OfferWindow? { nil }
    public func clear() async -> Bool { false }
}

public struct OfferWindowSaved: Sendable, Hashable, Codable {
    public var windows: [OfferWindow]
    public var unsent: [String]

    public init(windows: [OfferWindow] = [], unsent: [String] = []) {
        self.windows = windows
        self.unsent = unsent
    }
}

public protocol OfferWindowStore: Sendable {
    func load() -> OfferWindowSaved
    func save(_ saved: OfferWindowSaved)
}

public final class MemoryOfferWindowStore: OfferWindowStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: OfferWindowSaved

    public init(_ saved: OfferWindowSaved = OfferWindowSaved()) {
        self.saved = saved
    }

    public func load() -> OfferWindowSaved { lock.withLock { saved } }

    public func save(_ saved: OfferWindowSaved) { lock.withLock { self.saved = saved } }
}

public struct UserDefaultsOfferWindowStore: OfferWindowStore, @unchecked Sendable {
    public static let key = "campaign.offer_windows"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> OfferWindowSaved {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(OfferWindowSaved.self, from: $0) } ?? OfferWindowSaved()
    }

    public func save(_ saved: OfferWindowSaved) {
        defaults.set(saved.windows.isEmpty && saved.unsent.isEmpty ? nil : try? JSONEncoder().encode(saved), forKey: Self.key)
    }
}

public final class OfferWindows: @unchecked Sendable {
    private let server: any OfferWindowServer
    private let store: any OfferWindowStore
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    public init(server: any OfferWindowServer = NoOfferWindowServer(), store: any OfferWindowStore = MemoryOfferWindowStore(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.server = server
        self.store = store
        self.now = now
    }

    public var all: [OfferWindow] {
        let at = now()
        let kept = lock.withLock { store.load().windows }
        return Self.merged(kept, server.latest ?? [], at: at).map { $0.reread(at: at) }
    }

    public var unsent: [String] { lock.withLock { store.load().unsent } }

    public func window(_ offerID: String) -> OfferWindow? {
        all.first { $0.offerID == offerID }
    }

    public var states: [String: OfferWindowState] {
        Dictionary(all.map { ($0.offerID, $0.state) }, uniquingKeysWith: { _, last in last })
    }

    @discardableResult
    public func start(_ offer: CampaignTimedOffer) async -> OfferWindow? {
        guard let minutes = offer.windowMinutes else { return nil }
        if let existing = window(offer.id) { return existing }
        let at = now()
        let local = OfferWindowRules.start(existing: nil, offerID: offer.id, startedAt: at, serverNow: at, windowMinutes: minutes)
        update { saved in
            saved.windows.append(local)
            if !saved.unsent.contains(offer.id) { saved.unsent.append(offer.id) }
        }
        await send(offer.id, startedAt: local.startedAt)
        return window(offer.id) ?? local
    }

    public func sync() async {
        for offerID in unsent {
            guard let local = window(offerID) else { continue }
            await send(offerID, startedAt: local.startedAt)
        }
        guard let windows = await server.list() else { return }
        let at = now()
        update { saved in saved.windows = Self.merged(saved.windows, windows, at: at) }
    }

    private static func merged(_ local: [OfferWindow], _ server: [OfferWindow], at now: Date) -> [OfferWindow] {
        var merged: [String: OfferWindow] = Dictionary(local.map { ($0.offerID, $0) }, uniquingKeysWith: { _, last in last })
        for window in server { merged[window.offerID] = OfferWindowRules.merge(local: merged[window.offerID], server: window, now: now) }
        return merged.values.sorted { $0.offerID < $1.offerID }
    }

    @discardableResult
    public func use(_ offer: CampaignTimedOffer, packages: [PurchaseCatalogPackage], transaction: StoreTransaction) async -> OfferWindow? {
        guard let current = window(offer.id) else { return nil }
        let purchase = OfferWindowPurchase(transaction)
        let at = min(transaction.purchasedAt, now())
        guard let used = OfferWindowRules.use(current, packages: packages, purchase: purchase, now: at), used.state == .used else { return current }
        replace(used)
        if let answer = await server.use(offer.id, purchase: purchase, purchasedAt: at) {
            replace(OfferWindowRules.merge(local: window(offer.id), server: answer, now: now()) ?? used)
        }
        return window(offer.id)
    }

    public func clearOfferWindows(includingServer: Bool) async {
        forgetLocal()
        guard includingServer else { return }
        _ = await server.clear()
        server.forget()
    }

    public func forgetLocal() {
        server.forget()
        update { $0 = OfferWindowSaved() }
    }

    private func send(_ offerID: String, startedAt: Date) async {
        guard case .window(let answer) = await server.start(offerID, startedAt: startedAt) else { return }
        let at = now()
        update { saved in
            let local = saved.windows.first { $0.offerID == offerID }
            saved.windows.removeAll { $0.offerID == offerID }
            if let merged = OfferWindowRules.merge(local: local, server: answer, now: at) { saved.windows.append(merged) }
            saved.unsent.removeAll { $0 == offerID }
        }
    }

    private func replace(_ window: OfferWindow) {
        update { saved in
            saved.windows.removeAll { $0.offerID == window.offerID }
            saved.windows.append(window)
        }
    }

    private func update(_ change: (inout OfferWindowSaved) -> Void) {
        lock.withLock {
            var saved = store.load()
            change(&saved)
            store.save(saved)
        }
    }
}
