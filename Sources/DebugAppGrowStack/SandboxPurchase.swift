import Foundation
#if canImport(StoreKit) && os(iOS)
import StoreKit
#endif

struct SandboxPurchase: Sendable, Hashable {
    let id: UInt64
    let purchasedAt: Date
    let isSandbox: Bool
    let isRefunded: Bool

    static func latestToRefund(_ purchases: [SandboxPurchase]) -> UInt64? {
        purchases.filter { $0.isSandbox && !$0.isRefunded }.max { $0.purchasedAt < $1.purchasedAt }?.id
    }

    #if canImport(StoreKit) && os(iOS)
    static let canBeRefunded = true

    static func all() async -> [SandboxPurchase] {
        var purchases: [SandboxPurchase] = []
        for await case .verified(let transaction) in Transaction.all {
            purchases.append(SandboxPurchase(id: transaction.id, purchasedAt: transaction.purchaseDate, isSandbox: transaction.environment == .sandbox,
                                             isRefunded: transaction.revocationDate != nil))
        }
        return purchases
    }
    #else
    static let canBeRefunded = false

    static func all() async -> [SandboxPurchase] { [] }
    #endif
}
