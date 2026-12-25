import Foundation

public enum PurchasesEventValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    case bool(Bool)
}

public struct PurchasesEvent: Sendable, Hashable {
    public let name: String
    public let props: [String: PurchasesEventValue]

    public init(name: String, props: [String: PurchasesEventValue]) {
        self.name = name
        self.props = props
    }

    public static func entitlementChanged(from: Entitlement, to: Entitlement) -> PurchasesEvent {
        var props: [String: PurchasesEventValue] = [
            "from": .bool(from.isPremium), "to": .bool(to.isPremium), "state": .string(to.state.rawValue), "source": .string(to.source.rawValue),
        ]
        if let plan = to.plan { props["plan"] = .string(plan.rawValue) }
        return PurchasesEvent(name: "entitlement_changed", props: props)
    }

    public static func purchaseRejected(_ rejected: RejectedTransaction) -> PurchasesEvent {
        PurchasesEvent(name: "purchase_rejected", props: [
            "store": .string(rejected.transaction.store.rawValue), "product_id": .string(productToken(rejected.transaction.productID)), "reason": .string(token(rejected.reason)),
        ])
    }

    static func productToken(_ id: String) -> String {
        let kept = String(id.unicodeScalars.map { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", ".", "_", ":", "-": Character(scalar)
            default: Character("-")
            }
        }.prefix(64))
        return kept.isEmpty ? "unknown" : kept
    }

    static func token(_ text: String) -> String {
        let kept = String(text.lowercased().map { ("a"..."z").contains($0) || ("0"..."9").contains($0) ? $0 : "_" }.prefix(40))
        return kept.isEmpty ? "unknown" : kept
    }

    public static func purchaseRestored(_ outcome: RestoreOutcome) -> PurchasesEvent {
        switch outcome {
        case .restored(let transactions):
            PurchasesEvent(name: "purchase_restored", props: ["result": .string("restored"), "count": .int(transactions.count)])
        case .nothingToRestore:
            PurchasesEvent(name: "purchase_restored", props: ["result": .string("nothing"), "count": .int(0)])
        case .failed(let failure):
            PurchasesEvent(name: "purchase_restored", props: ["result": .string("failed"), "count": .int(0), "failure": .string(token(failure.code))])
        }
    }
}
