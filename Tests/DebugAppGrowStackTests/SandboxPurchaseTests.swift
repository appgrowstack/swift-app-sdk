@testable import DebugAppGrowStack
import Foundation
import Testing

struct SandboxPurchaseTests {
    private func purchase(_ id: UInt64, day: Double, sandbox: Bool = true, refunded: Bool = false) -> SandboxPurchase {
        SandboxPurchase(id: id, purchasedAt: Date(timeIntervalSince1970: day * 86_400), isSandbox: sandbox, isRefunded: refunded)
    }

    @Test func theLatestSandboxPurchaseThatIsNotRefundedIsPicked() {
        let purchases = [purchase(1, day: 1), purchase(2, day: 3), purchase(3, day: 2), purchase(4, day: 4, refunded: true), purchase(5, day: 5, sandbox: false)]
        #expect(SandboxPurchase.latestToRefund(purchases) == 2)
        #expect(SandboxPurchase.latestToRefund(purchases.filter { $0.isRefunded || !$0.isSandbox }) == nil)
        #expect(SandboxPurchase.latestToRefund([]) == nil)
    }
}
