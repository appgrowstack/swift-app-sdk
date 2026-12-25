import Foundation

struct HeldPurchase: Sendable, Hashable, Codable {
    let productID: String
    let expiresAt: Date
    let originalIDs: Set<String>

    var onlyID: String? { originalIDs.count == 1 ? originalIDs.first : nil }

    func ends(at date: Date) -> Bool {
        abs(expiresAt.timeIntervalSince(date)) <= 1
    }

    func isSamePeriod(as entitlement: ServerEntitlement) -> Bool {
        entitlement.productID == productID && entitlement.expiresAt.map(ends) == true
    }
}

extension Entitlement {
    var isRefundOnDevice: Bool { state == .revoked && source == .local }
}
