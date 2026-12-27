import AppEnvironment
import Foundation
import Observation

@MainActor
@Observable
public final class DebugMenu {
    public let resets: [DebugReset]
    public let scenarios: [DebugScenario]
    public let text: DebugText
    @ObservationIgnored public let state: DebugOverridesState
    @ObservationIgnored public let records: DebugRecords
    @ObservationIgnored public let connection: any DebugConnection
    @ObservationIgnored private let deviceNow: @Sendable () -> Date
    @ObservationIgnored private let terminate: @MainActor () -> Void
    @ObservationIgnored private var waiting: CheckedContinuation<String?, Never>?

    public private(set) var isOpen = false
    public private(set) var visibility: DebugVisibility
    public private(set) var overrides: DebugOverrides
    public private(set) var question: DebugQuestion?
    public private(set) var unknownScenario: String?
    public private(set) var isInternalDevice: Bool
    public private(set) var isAskingForRefund = false
    public private(set) var purchaseToRefund: UInt64?
    public private(set) var refundResult: DebugRefundResult?

    public init(connection: any DebugConnection, store: any DebugOverrideStore, resets: [DebugReset] = [], scenarios: [DebugScenario] = [],
                records: DebugRecords = DebugRecords(), text: DebugText = .current, deviceNow: @escaping @Sendable () -> Date = { Date() },
                terminate: @escaping @MainActor () -> Void = { exit(0) }) {
        let visibility = DebugVisibility.resolve(reason: connection.reason, marks: connection.marks)
        self.connection = connection
        self.resets = Self.unique(resets)
        self.scenarios = Self.unique(scenarios)
        self.records = records
        self.text = text
        self.deviceNow = deviceNow
        self.terminate = terminate
        self.visibility = visibility
        self.state = DebugOverridesState(store: store, visibility: visibility)
        self.overrides = store.overrides
        self.isInternalDevice = connection.isInternalDevice
        connection.apply(state.effective, readsOverrides: visibility.readsOverrides, changed: nil)
    }

    private static func unique<T: Identifiable>(_ list: [T]) -> [T] where T.ID == String {
        var seen: Set<String> = []
        return list.filter { seen.insert($0.id).inserted }
    }

    public var items: [DebugItem] {
        DebugItems.visible(DebugItems.all(resets: resets.map(\.id), scenarios: scenarios.map(\.id), sessions: connection.hasSessions,
                                          refunds: connection.asksForRefunds),
                           for: visibility)
    }

    public var effectiveOverrides: DebugOverrides {
        visibility.readsOverrides ? overrides : .none
    }

    public var canOverride: Bool { visibility.shows(.override) }

    public func title(_ item: DebugItem) -> String {
        text.title(item, resets: Dictionary(resets.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }),
                   scenarios: Dictionary(scenarios.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }))
    }

    public var summary: String {
        text.summary(effectiveOverrides)
    }

    public var isChanged: Bool {
        !effectiveOverrides.isEmpty
    }

    public func updateVisibility() {
        let next = DebugVisibility.resolve(reason: connection.reason, marks: connection.marks)
        isInternalDevice = connection.isInternalDevice
        guard next != visibility else { return }
        let readBefore = visibility.readsOverrides
        visibility = next
        state.visibility = next
        if readBefore != next.readsOverrides { connection.apply(state.effective, readsOverrides: next.readsOverrides, changed: nil) }
    }

    @discardableResult
    public func open(via: DebugOpening) async -> Bool {
        updateVisibility()
        var refreshed = false
        if via == .link, visibility.build == .store {
            await connection.refresh()
            updateVisibility()
            refreshed = true
        }
        guard visibility.opens(via), !visibility.groups.isEmpty else { return false }
        if !isOpen { connection.record(.menuOpened(via)) }
        isOpen = true
        if !refreshed {
            await connection.refresh()
            updateVisibility()
        }
        return true
    }

    public func close() {
        isOpen = false
        endRefund(nil)
    }

    @discardableResult
    public func handle(_ url: URL) -> Bool {
        guard let link = DebugLink(url) else { return false }
        switch link {
        case .open:
            Task { await open(via: .link) }
            return true
        case .preview:
            updateVisibility()
            guard canOverride, connection.preview(url) else { return false }
            connection.record(.overrideChanged(.experiment, value: "preview"))
            return true
        case .ownerClaim:
            Task {
                guard await connection.claimOwner(url) else { return }
                await connection.refresh()
                updateVisibility()
                await open(via: .link)
            }
            return true
        }
    }

    public func start(_ launch: DebugLaunch) async {
        if let payload = launch.preview, canOverride, connection.preview(payload: payload) {
            connection.record(.overrideChanged(.experiment, value: "preview"))
        }
        if let id = launch.scenario, visibility.shows(.development) {
            if scenarios.contains(where: { $0.id == id }) {
                await apply(scenario: id, closesApp: false)
            } else {
                unknownScenario = id
            }
        }
        if launch.opensMenu { await open(via: .launch) }
    }

    private func change(_ kind: DebugOverrideKind, value: String, _ edit: (inout DebugOverrides) -> Void) {
        guard canOverride else { return }
        var next = state.saved
        edit(&next)
        guard next != state.saved else { return }
        state.saved = next
        overrides = next
        connection.apply(state.effective, readsOverrides: visibility.readsOverrides, changed: kind)
        connection.record(.overrideChanged(kind, value: value))
    }

    public func setEntitlement(_ override: DebugEntitlementOverride?) {
        let value = override.map { [$0.kind.rawValue, $0.productID].compactMap { $0 }.joined(separator: ":") } ?? "off"
        change(.entitlement, value: value) { $0.entitlement = override }
    }

    public func setPurchaseSimulation(_ on: Bool) {
        change(.purchase, value: on ? "on" : "off") { $0.purchaseSimulation = on }
    }

    public func changeClock(_ change: DebugClockChange) {
        let offset = DebugClockRules.apply([change], to: state.saved.clockOffset, deviceNow: deviceNow())
        self.change(.clock, value: offset == 0 ? "off" : String(offset)) { $0.clockOffset = offset }
    }

    public func pin(experiment: String, variant: String?) {
        change(.experiment, value: variant.map { "\(experiment):\($0)" } ?? "off") { $0.experiments[experiment] = variant }
    }

    public func setSource(_ source: DebugSource?) async {
        guard visibility.shows(.development) else { return }
        change(.source, value: source?.name ?? "off") { $0.source = source }
        for id in [DebugResets.campaignSet, DebugResets.campaignCounts, DebugResets.entitlementCache] { await connection.resetSDK(id) }
        terminate()
    }

    public func setInternalDevice(_ on: Bool) {
        connection.setInternalDevice(on)
        isInternalDevice = connection.isInternalDevice
    }

    public func reset(_ id: String) async {
        guard canOverride else { return }
        let registered = Set(resets.map(\.id))
        guard registered.contains(id) || DebugResets.sdk.contains(id) else { return }
        for part in DebugResets.chain(id, registered: registered) { await run(part) }
        connection.record(.reset(id: DebugItemID.reset(id)))
    }

    private func run(_ id: String) async {
        if let reset = resets.first(where: { $0.id == id }) {
            await reset.reset()
        } else if id == DebugResets.overrides {
            state.saved = .none
            overrides = .none
            connection.apply(.none, readsOverrides: visibility.readsOverrides, changed: nil)
        } else {
            await connection.resetSDK(id)
        }
    }

    public func resetEverything() async {
        guard canOverride else { return }
        for id in DebugResets.order(app: resets.map(\.id)) { await run(id) }
        connection.renewInstall()
        connection.record(.reset(id: DebugItemID.resetEverything))
        terminate()
    }

    public func apply(scenario id: String) async {
        await apply(scenario: id, closesApp: true)
    }

    private func apply(scenario id: String, closesApp: Bool) async {
        guard visibility.shows(.development), let scenario = scenarios.first(where: { $0.id == id }) else { return }
        await scenario.apply(DebugScenarioContext(menu: self))
        connection.record(.scenarioApplied(id: id))
        if closesApp { terminate() }
    }

    public func present(campaign: String) async {
        guard canOverride else { return }
        close()
        await connection.present(campaign: campaign)
    }

    public func present(placement: String) async {
        guard canOverride else { return }
        close()
        await connection.present(placement: placement)
    }

    public func present(screen: String, placement: String) async {
        guard canOverride else { return }
        close()
        await connection.present(screen: screen, placement: placement)
    }

    public func open(link raw: String) -> Bool {
        guard canOverride, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return handle(url)
    }

    public func askForRefund() async {
        guard canOverride, connection.asksForRefunds, !isAskingForRefund else { return }
        isAskingForRefund = true
        refundResult = nil
        let purchase = await connection.sandboxPurchaseToRefund()
        guard isAskingForRefund else { return }
        if let purchase { purchaseToRefund = purchase } else { endRefund(.nothing) }
    }

    public func endRefund(_ result: DebugRefundResult?) {
        purchaseToRefund = nil
        isAskingForRefund = false
        if let result { refundResult = result }
    }

    public func clearOffers() async {
        guard canOverride else { return }
        await connection.clearOffers(includingServer: !connection.marks.isEmpty)
        connection.record(.reset(id: DebugItemID.offersClear))
    }

    public func board(_ id: String) async -> [DebugRow] {
        var rows = await connection.board(id)
        if id == DebugItemID.boardState {
            rows.insert(DebugRow("build", "\(visibility.build.rawValue) (\(connection.reason.rawValue))"), at: 0)
            rows.append(DebugRow("overrides", visibility.readsOverrides ? "read" : "not read"))
            if let unknownScenario { rows.append(DebugRow(text.unknownScenario, unknownScenario)) }
        }
        return rows
    }

    public func export() async -> DebugExport {
        var export = await connection.export(overrides: state.saved, readsOverrides: visibility.readsOverrides)
        export.traces = records.traces.recent
        export.events = records.events.recent
        return export
    }

    public func exportText() async -> String {
        await export().text()
    }

    public func askPurchase(productID: String) async -> DebugPurchaseChoice {
        (await ask(.purchase(productID: productID))).flatMap(DebugPurchaseChoice.init(rawValue:)) ?? .cancelled
    }

    public func askRestore() async -> DebugRestoreChoice {
        (await ask(.restore)).flatMap(DebugRestoreChoice.init(rawValue:)) ?? .failed
    }

    private func ask(_ next: DebugQuestion) async -> String? {
        guard waiting == nil else { return nil }
        question = next
        return await withCheckedContinuation { waiting = $0 }
    }

    public func answer(_ raw: String?) {
        let continuation = waiting
        waiting = nil
        question = nil
        continuation?.resume(returning: raw)
    }
}
