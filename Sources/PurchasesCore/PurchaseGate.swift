import Foundation

package final class PurchaseGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isBuying = false

    package init() {}

    package var isBusy: Bool { lock.withLock { isBuying } }

    package func buy(_ purchase: () async -> PurchaseOutcome) async -> PurchaseOutcome {
        let entered = lock.withLock {
            defer { isBuying = true }
            return !isBuying
        }
        guard entered else { return .cancelled }
        defer { lock.withLock { isBuying = false } }
        return await purchase()
    }
}
