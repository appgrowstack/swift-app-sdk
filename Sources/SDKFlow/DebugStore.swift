import AnalyticsCore
import AppEnvironment
import AppGrowStackCore
import DebugAppGrowStack
import DebugCore
import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import PurchasesTesting

final class RecordedNames: AnalyticsClient, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var names: [String] { lock.withLock { stored } }
    func track(_ event: any AnalyticsEvent) { lock.withLock { stored.append(event.name) } }
    func setUserProperty(_ property: any AnalyticsUserProperty) {}
}

@MainActor
final class DebugStore: Store {
    let env: Env
    let fake = FakePurchasing()
    var stack: AppGrowStack?
    var menu: DebugMenu?
    var purchases: AppGrowStackPurchases?
    var recorded = RecordedNames()
    var buying: Task<PurchaseOutcome, Never>?
    var bought: PurchaseOutcome?
    var lastOutcome: J = .null
    init(env: Env) { self.env = env }
    let name = "debug"
    let operations = ["launch", "open", "override_entitlement", "simulate", "clock", "purchase", "answer", "reset"]

    var state: J {
        guard let menu, let stack else { return .null }
        let visibility = menu.visibility
        let overrides = menu.effectiveOverrides
        let answer = purchases?.entitlements.current ?? .initial
        let context: J = menu.state.envelope.map { envelope in
            .object(["overrides": .array(envelope.kinds.map { .string($0.rawValue) }),
                     "clock_offset_s": envelope.clockOffset.map(J.int) ?? .null])
        } ?? .null
        let question: J = switch menu.question {
        case .purchase(let product): .object(["kind": .string("purchase"), "product_id": .string(product)])
        case .restore: .object(["kind": .string("restore")])
        case nil: .null
        }
        return .object([
            "visibility": .object([
                "build": .string(visibility.build.rawValue),
                "groups": .object(Dictionary(uniqueKeysWithValues: DebugItemGroup.allCases.map { ($0.rawValue, J.bool(visibility.shows($0))) })),
                "reads_overrides": .bool(visibility.readsOverrides)
            ]),
            "open": .bool(menu.isOpen),
            "items": .array(menu.items.map { .string($0.id) }),
            "overrides": .object([
                "entitlement": overrides.entitlement.map { .object(["kind": .string($0.kind.rawValue), "product_id": $0.productID.map(J.string) ?? .null]) } ?? .null,
                "purchase_simulation": .bool(overrides.purchaseSimulation),
                "clock_offset_s": .int(overrides.clockOffset)
            ]),
            "context": context,
            "clock_now_ms": .int(Int((stack.clock.now().timeIntervalSince1970 * 1000).rounded())),
            "entitlement": .object([
                "is_premium": .bool(answer.isPremium),
                "source": .string(answer.source.rawValue),
                "product_id": answer.productID.map(J.string) ?? .null,
                "plan": answer.plan.map { .string($0.rawValue) } ?? .null
            ]),
            "question": question,
            "store_purchases": .int(fake.purchases.count),
            "last_outcome": lastOutcome,
            "recorded": .array(recorded.names.map(J.string))
        ])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            try await launch(args)
        case "open":
            guard let via = args["via"]?.string.flatMap(DebugOpening.init(rawValue:)) else { throw FlowError(code: "bad_args", message: "via") }
            try await require().open(via: via)
        case "override_entitlement":
            let kind = try args["kind"]?.string.map { raw in
                guard let kind = DebugEntitlementOverride.Kind(rawValue: raw) else { throw FlowError(code: "bad_args", message: "kind") }
                return kind
            }
            let menu = try require()
            menu.setEntitlement(kind.map { DebugEntitlementOverride(kind: $0, productID: args["product_id"]?.string) })
            await menu.appGrowStack?.settle()
        case "simulate":
            guard let on = args["on"]?.bool else { throw FlowError(code: "bad_args", message: "on") }
            try require().setPurchaseSimulation(on)
        case "clock":
            let change: DebugClockChange
            if let seconds = args["add_s"]?.int {
                change = .add(seconds: seconds)
            } else if let ms = args["set_at"]?.int {
                change = .set(at: Date(timeIntervalSince1970: Double(ms) / 1000))
            } else if args["reset"]?.bool == true {
                change = .reset
            } else {
                throw FlowError(code: "bad_args", message: "add_s | set_at | reset")
            }
            try require().changeClock(change)
        case "purchase":
            try await purchase(args)
        case "answer":
            let menu = try require()
            guard let answer = args["answer"]?.string else { throw FlowError(code: "bad_args", message: "answer") }
            guard menu.question != nil else { throw FlowError(code: "op_failed", message: "no question for \(answer)") }
            menu.answer(answer)
            try await finish()
        case "reset":
            guard let id = args["id"]?.string else { throw FlowError(code: "bad_args", message: "id") }
            try await require().reset(id)
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func launch(_ args: J) async throws {
        buying?.cancel()
        buying = nil
        lastOutcome = .null
        recorded = RecordedNames()
        let reason = try args["reason"]?.string.map { raw in
            guard let reason = AppEnvironment.Reason(rawValue: raw) else { throw FlowError(code: "bad_args", message: "reason") }
            return reason
        } ?? .simulator
        let catalog = args["catalog"].flatMap { try? PurchaseCatalog(json: $0.data) } ?? .empty
        let created = env.stack(firstSeenMs: nil, reason: reason)
        let debug = created.debugMenu(store: MemoryDebugOverrideStore(), defaults: UserDefaults(suiteName: "sdk-flow-\(UUID().uuidString)")!,
                                      launch: .none, terminate: {})
        _ = debug.recording(recorded)
        let fake = fake
        let bought = AppGrowStackPurchases(stack: created, purchasing: debug.purchasing(Purchasing { _ in fake }), store: MemoryEntitlementStore(),
                                           catalog: { catalog }, overriding: debug.entitlementOverriding)
        debug.connect(purchases: bought, catalog: { catalog })
        stack = created
        menu = debug
        purchases = bought
        await bought.entitlements.foreground()
        await debug.appGrowStack?.settle()
    }

    private func purchase(_ args: J) async throws {
        guard let resolver = purchases?.entitlements else { throw FlowError(code: "op_failed", message: "launch first") }
        guard let id = args["package_id"]?.string else { throw FlowError(code: "bad_args", message: "package_id") }
        guard let product = args["product_id"]?.string else { throw FlowError(code: "bad_args", message: "product_id") }
        guard let plan = args["plan"]?.string.flatMap(PurchasePlan.init(rawValue:)) else { throw FlowError(code: "bad_args", message: "plan") }
        let package = PurchasePackage(id: id, offering: OfferingID("default"), productID: product, plan: plan, price: "",
                                      basePlan: args["base_plan"]?.string)
        bought = nil
        let started = Task { [weak self] in
            let outcome = await resolver.purchase(package)
            self?.bought = outcome
            return outcome
        }
        buying = started
        let menu = try require()
        for _ in 0..<500 {
            if menu.question != nil { return }
            try await Task.sleep(for: .milliseconds(5))
            if menu.question != nil { return }
            if bought != nil { break }
        }
        try await finish()
    }

    private func finish() async throws {
        guard let started = buying else { return }
        buying = nil
        let outcome = await started.value
        await menu?.appGrowStack?.settle()
        let word: String = switch outcome {
        case .purchased: "purchased"
        case .cancelled: "cancelled"
        case .pending: "pending"
        case .failed: "failed"
        }
        lastOutcome = .string(word)
    }

    private func require() throws -> DebugMenu {
        guard let menu else { throw FlowError(code: "op_failed", message: "launch first") }
        return menu
    }
}
