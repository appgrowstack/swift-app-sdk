import CampaignCore
import Foundation
import PurchasesCore
import PurchasesTesting

@MainActor
public final class FakePaywallPresenter: PaywallPresenting {
    public struct Shown: Sendable, Hashable {
        public let handle: Int
        public let screen: String
        public let flowStep: String?
        public let closeButton: Bool
        public let offerBanner: Bool
        public let offer: RemoteScreenOffer?
        public let how: How
    }

    public enum How: Sendable, Hashable {
        case open, replace, reopen, minimal
    }

    @MainActor
    private final class Step {
        var request: RemoteScreenRequest?
        var pending: [PaywallStepEnd] = []
        var waiter: CheckedContinuation<PaywallStepEnd, Never>?
        var closed = false
        let removal = ScreenRemoval()
    }

    public var onPurchased: (@MainActor (StoreTransaction) -> Void)?
    public var refusesOpen = false
    public var refusesMinimal = false
    public var beforeOpening: (@MainActor () async -> Void)?
    public var openTakesMs = 0
    public private(set) var shown: [Shown] = []
    public private(set) var closed: [Int] = []
    public private(set) var ended: [String] = []
    public private(set) var seeded: [String: Data] = [:]
    public private(set) var minimal: MinimalPaywallModel?
    public var onShow: (@MainActor (Shown) -> Void)?
    private var steps: [Int: Step] = [:]
    private var order: [Int] = []
    private var nextID = 0
    private var leaving: Set<Int> = []

    public init() {}

    public var openHandles: [Int] { order }

    public var top: Shown? { shown.last { order.last == $0.handle } }

    public func end(_ end: PaywallStepEnd) {
        guard let id = order.last, let step = steps[id] else { return }
        deliver(end, to: step)
    }

    public func purchase(_ transaction: StoreTransaction) {
        onPurchased?(transaction)
        end(.purchased)
    }

    public func paywallCloseFor(_ request: RemoteScreenRequest) -> CampaignPaywallClose? {
        guard request.screen.kind == .paywall else { return nil }
        return CampaignPaywallClose(placement: request.placement, campaign: request.campaign, screen: request.screen.id,
                                    outcome: .declined, seconds: 5, via: .closeButton)
    }

    public func seed(_ bundles: [String: Data]) async {
        seeded.merge(bundles) { _, new in new }
    }

    public func openStep(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                         presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle? {
        await beforeOpening?()
        guard !refusesOpen else { return nil }
        let id = add(request)
        note(id, request, how: .open)
        let presentAt = SystemRemoteScreenClock().nowMs()
        if openTakesMs > 0 { await SystemRemoteScreenClock().sleep(ms: openTakesMs) }
        presented(RemoteScreenPresented(screen: request.screen.id, render: .prepared, miss: .none, readyAtMs: presentAt, presentAtMs: presentAt,
                                        presentedAtMs: SystemRemoteScreenClock().nowMs()))
        return PaywallStepHandle(id, removal: steps[id]?.removal)
    }

    public func replaceStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest,
                            presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle? {
        guard !refusesOpen, let step = steps[handle.id] else { return nil }
        step.request = request
        step.pending = []
        note(handle.id, request, how: .replace)
        if openTakesMs > 0 { await SystemRemoteScreenClock().sleep(ms: openTakesMs) }
        let presentAt = SystemRemoteScreenClock().nowMs()
        presented(RemoteScreenPresented(screen: request.screen.id, render: .prepared, miss: .none, readyAtMs: presentAt, presentAtMs: presentAt,
                                        presentedAtMs: SystemRemoteScreenClock().nowMs()))
        return handle
    }

    public func reopenStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest) async -> Bool {
        guard let step = steps[handle.id], !leaving.contains(handle.id) else { return false }
        step.request = request
        step.pending = []
        note(handle.id, request, how: .reopen)
        return true
    }

    public func waitStep(_ handle: PaywallStepHandle) async -> PaywallStepEnd {
        guard let step = steps[handle.id] else { return .closed(.action) }
        if !step.pending.isEmpty { return step.pending.removeFirst() }
        return await withCheckedContinuation { step.waiter = $0 }
    }

    public func closeStep(_ handle: PaywallStepHandle) async {
        guard let index = order.firstIndex(of: handle.id) else { return }
        for id in order[index...] {
            closed.append(id)
            if let step = steps[id] { deliver(.closed(.action), to: step) }
            steps[id] = nil
        }
        order.removeSubrange(index...)
    }

    public private(set) var left: [Int] = []

    public func leaveStep(_ handle: PaywallStepHandle) async {
        left.append(handle.id)
        await closeStep(handle)
    }

    public func leftWithThePerson(_ handle: PaywallStepHandle) -> Bool { leaving.contains(handle.id) }

    public func personLeaves(_ handles: [Int]) {
        leaving.formUnion(handles)
        if let top = order.last, leaving.contains(top) { end(.personChanged) }
    }

    package func appRemoves(_ handles: [Int], end: PaywallStepEnd = .closed(.action)) {
        for id in handles { steps[id]?.removal.mark() }
        self.end(end)
    }

    public func interruptSteps(_ end: PaywallStepEnd) {
        self.end(end)
    }

    public func endStep(_ handle: PaywallStepHandle) -> CampaignPaywallClose? {
        guard let request = steps[handle.id]?.request else { return nil }
        ended.append(request.screen.id)
        return paywallCloseFor(request)
    }

    public func openMinimal(_ model: MinimalPaywallModel) async -> PaywallStepHandle? {
        guard !refusesMinimal else { return nil }
        let id = add(nil)
        minimal = model
        model.onEnd = { [weak self] end in
            guard let self, let step = self.steps[id] else { return }
            self.deliver(end, to: step)
        }
        let shown = Shown(handle: id, screen: "minimal", flowStep: nil, closeButton: model.closable, offerBanner: false, offer: nil, how: .minimal)
        self.shown.append(shown)
        onShow?(shown)
        return PaywallStepHandle(id, removal: steps[id]?.removal)
    }

    private func add(_ request: RemoteScreenRequest?) -> Int {
        nextID += 1
        let step = Step()
        step.request = request
        steps[nextID] = step
        order.append(nextID)
        return nextID
    }

    private func note(_ id: Int, _ request: RemoteScreenRequest, how: How) {
        let shown = Shown(handle: id, screen: request.screen.id, flowStep: request.paywall?.flowStep, closeButton: request.showsCloseButton,
                          offerBanner: request.paywall?.step?.offerBanner ?? false, offer: request.paywall?.offer, how: how)
        self.shown.append(shown)
        onShow?(shown)
    }

    private func deliver(_ end: PaywallStepEnd, to step: Step) {
        if let waiter = step.waiter {
            step.waiter = nil
            waiter.resume(returning: end)
        } else {
            step.pending.append(end)
        }
    }
}

public final class FakeOfferWindowServer: OfferWindowServer, @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [String: OfferWindow] = [:]
    private var started: [String] = []
    private var used: [String] = []
    private var cleared = 0
    public var knowsPerson: Bool
    public var reachable: Bool
    public var windowMinutes: [String: Int]

    public init(windows: [OfferWindow] = [], knowsPerson: Bool = true, reachable: Bool = true, windowMinutes: [String: Int] = [:]) {
        self.windows = Dictionary(windows.map { ($0.offerID, $0) }, uniquingKeysWith: { _, last in last })
        self.knowsPerson = knowsPerson
        self.reachable = reachable
        self.windowMinutes = windowMinutes
    }

    public var stored: [OfferWindow] { lock.withLock { windows.values.sorted { $0.offerID < $1.offerID } } }
    public var starts: [String] { lock.withLock { started } }
    public var uses: [String] { lock.withLock { used } }
    public var clears: Int { lock.withLock { cleared } }

    public func start(_ offerID: String, startedAt: Date) async -> OfferWindowStartAnswer {
        lock.withLock {
            started.append(offerID)
            guard reachable else { return .failed }
            guard knowsPerson else { return .noPerson }
            if let existing = windows[offerID] { return .window(existing) }
            let minutes = windowMinutes[offerID] ?? 15
            let window = OfferWindowRules.start(existing: nil, offerID: offerID, startedAt: startedAt, serverNow: startedAt, windowMinutes: minutes)
            windows[offerID] = window
            return .window(window)
        }
    }

    public func list() async -> [OfferWindow]? {
        lock.withLock { reachable ? windows.values.sorted { $0.offerID < $1.offerID } : nil }
    }

    public func use(_ offerID: String, purchase: OfferWindowPurchase, purchasedAt: Date) async -> OfferWindow? {
        lock.withLock {
            used.append(offerID)
            guard reachable, var window = windows[offerID] else { return nil }
            window.state = .used
            window.usedAt = purchasedAt
            windows[offerID] = window
            return window
        }
    }

    public func clear() async -> Bool {
        lock.withLock {
            cleared += 1
            windows = [:]
            return reachable
        }
    }
}

extension FakePurchasing {
    public convenience init(screens: [OfferingID: [RemoteScreenProduct]], purchaseOutcome: PurchaseOutcome? = nil,
                            restoreOutcome: RestoreOutcome = .nothingToRestore) {
        self.init(offerings: screens.map { id, products in PurchaseOffering(id: id, packages: products.map { $0.package(offering: id) }) },
                  purchaseOutcome: purchaseOutcome, restoreOutcome: restoreOutcome)
    }
}
