import CampaignAppGrowStack
import CampaignCore
import Foundation
import PurchasesCore

@MainActor
final class PaywallStore: Store {
    let env: Env
    let saved = MemoryOfferWindowStore()
    var offers: [CampaignTimedOffer] = []
    var catalog = PurchaseCatalog.empty
    var windows: OfferWindows?
    init(env: Env) { self.env = env }
    let name = "paywall"
    let operations = ["launch", "open", "sync", "purchased"]

    var state: J {
        let all = windows?.all ?? []
        func ms(_ date: Date?) -> J { date.map { .int(Int(($0.timeIntervalSince1970 * 1000).rounded())) } ?? .null }
        return .object([
            "windows": .array(all.map { window in
                .object(["offer_id": .string(window.offerID), "started_at": ms(window.startedAt), "ends_at": ms(window.endsAt),
                         "state": .string(window.state.rawValue), "used_at": ms(window.usedAt)])
            }),
            "unsent": .array((windows?.unsent ?? []).map(J.string)),
        ])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            catalog = args["catalog"].flatMap { try? PurchaseCatalog(json: $0.data) } ?? .empty
            offers = try (args["offers"]?.array ?? []).map(offer)
            let stack = env.stack(firstSeenMs: nil)
            windows = OfferWindows(server: AppGrowStackOfferWindowServer(stack: stack), store: saved, now: { [env] in env.now })
        case "open":
            guard let id = args["offer"]?.string, let offer = offers.first(where: { $0.id == id }) else {
                throw FlowError(code: "bad_args", message: "offer")
            }
            try await require().start(offer)
        case "sync":
            try await require().sync()
        case "purchased":
            guard let store = args["store"]?.string.flatMap(StoreName.init(rawValue:)), let product = args["product_id"]?.string else {
                throw FlowError(code: "bad_args", message: "store, product_id")
            }
            let purchasedMs = args["purchased_at"]?.int ?? env.clock.nowMs()
            let transaction = StoreTransaction(store: store, productID: product, originalID: "flow-\(purchasedMs)",
                                               purchasedAt: Date(timeIntervalSince1970: Double(purchasedMs) / 1000), environment: .production,
                                               signed: "flow", basePlan: args["base_plan"]?.string)
            let windows = try require()
            for window in windows.all where window.state == .open {
                guard let offer = offers.first(where: { $0.id == window.offerID }), let offering = offer.offering,
                      let packages = catalog.packages(offering) else { continue }
                await windows.use(offer, packages: packages, transaction: transaction)
            }
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func offer(_ value: J) throws -> CampaignTimedOffer {
        guard let id = value["id"]?.string, let offering = value["offering"]?.string, let minutes = value["window_minutes"]?.int else {
            throw FlowError(code: "bad_args", message: "offers")
        }
        let store = value["store_offer"].map { CampaignTimedOffer.StoreOffer(ios: $0["ios"]?.string, android: $0["android"]?.string) }
        return CampaignTimedOffer(id: id, offering: OfferingID(offering), windowMinutes: minutes, storeOffer: store)
    }

    private func require() throws -> OfferWindows {
        guard let windows else { throw FlowError(code: "op_failed", message: "launch first") }
        return windows
    }
}
