import Foundation

public struct RejectedTransaction: Sendable, Hashable {
    public let transaction: StoreTransaction
    public let reason: String

    public init(transaction: StoreTransaction, reason: String) {
        self.transaction = transaction
        self.reason = reason
    }
}

public struct PostponedTransaction: Sendable, Hashable {
    public static let storeUnavailable = "store_unavailable"

    public let transaction: StoreTransaction
    public let reason: String

    public init(transaction: StoreTransaction, reason: String) {
        self.transaction = transaction
        self.reason = reason
    }
}

public struct EntitlementSending: Sendable, Hashable {
    public let answer: ServerEntitlement?
    public let unsent: [StoreTransaction]
    public let postponed: [PostponedTransaction]
    public let rejected: [RejectedTransaction]

    public init(answer: ServerEntitlement?, unsent: [StoreTransaction] = [], postponed: [PostponedTransaction] = [], rejected: [RejectedTransaction] = []) {
        self.answer = answer
        self.unsent = unsent
        self.postponed = postponed
        self.rejected = rejected
    }
}
