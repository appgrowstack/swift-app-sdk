import Foundation
import PurchasesAppGrowStack
import PurchasesCore
import PurchasesTesting

@MainActor
final class PurchasesStore: Store {
    let env: Env
    let saved = MemoryEntitlementStore()
    let fake = FakePurchasing()
    var catalog = PurchaseCatalog.empty
    var resolver: EntitlementResolver?
    var lastOutcome: J = .null
    init(env: Env) { self.env = env }
    let name = "purchases"
    let operations = ["launch", "foreground", "refresh", "purchase"]

    var state: J {
        let answer = resolver?.current ?? .initial
        func ms(_ date: Date?) -> J { date.map { .int(Int(($0.timeIntervalSince1970 * 1000).rounded())) } ?? .null }
        return .object([
            "entitlement": .object([
                "is_premium": .bool(answer.isPremium),
                "state": .string(answer.state.rawValue),
                "source": .string(answer.source.rawValue),
                "product_id": answer.productID.map(J.string) ?? .null,
                "plan": answer.plan.map { .string($0.rawValue) } ?? .null,
                "expires_at": ms(answer.expiresAt),
                "checked_at": ms(answer.checkedAt)
            ]),
            "cached_at": ms(saved.record.cache?.readAt),
            "unsent": .int(saved.record.unsent.count),
            "last_outcome": lastOutcome
        ])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            catalog = args["catalog"].flatMap { try? PurchaseCatalog(json: $0.data) } ?? .empty
            fake.entitlement = try args["store_entitlement"]?.object.map { entry in
                guard let product = entry["product_id"]?.string else { throw FlowError(code: "bad_args", message: "product_id") }
                return StoreEntitlement(productID: product, expiresAt: nil, basePlan: entry["base_plan"]?.string)
            }
            fake.transactions = try (args["transactions"]?.array ?? []).map { try transaction($0) }
            let current = catalog
            let created = AppGrowStackPurchases(stack: env.stack(firstSeenMs: nil), purchasing: Purchasing { [fake] _ in fake },
                                                store: saved, catalog: { current }).entitlements
            resolver = created
            lastOutcome = .null
            await created.foreground()
        case "foreground":
            try await require().foreground()
        case "refresh":
            try await require().refresh(force: args["force"]?.bool == true)
        case "purchase":
            let bought = try transaction(args)
            guard let id = args["package_id"]?.string else { throw FlowError(code: "bad_args", message: "package_id") }
            guard let plan = args["plan"]?.string.flatMap(PurchasePlan.init(rawValue:)) else { throw FlowError(code: "bad_args", message: "plan") }
            let package = PurchasePackage(id: id, offering: OfferingID("default"), productID: bought.productID, plan: plan, price: "",
                                          basePlan: bought.basePlan)
            fake.purchaseOutcome = .purchased(bought)
            fake.entitlement = StoreEntitlement(productID: bought.productID, expiresAt: nil, basePlan: bought.basePlan)
            let outcome = try await require().purchase(package)
            if case .purchased = outcome { lastOutcome = .string("purchased") } else { lastOutcome = .string("\(outcome)") }
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func transaction(_ value: J) throws -> StoreTransaction {
        guard let original = value["original_id"]?.string else { throw FlowError(code: "bad_args", message: "original_id") }
        guard let store = value["store"]?.string.flatMap(StoreName.init(rawValue:)) else { throw FlowError(code: "bad_args", message: "store") }
        guard let product = value["product_id"]?.string else { throw FlowError(code: "bad_args", message: "product_id") }
        let purchasedMs = value["purchased_at"]?.int ?? env.clock.nowMs()
        return StoreTransaction(store: store, productID: product, originalID: original,
                                purchasedAt: Date(timeIntervalSince1970: Double(purchasedMs) / 1000), environment: .production,
                                signed: original, basePlan: value["base_plan"]?.string)
    }

    private func require() throws -> EntitlementResolver {
        guard let resolver else { throw FlowError(code: "op_failed", message: "launch first") }
        return resolver
    }
}
