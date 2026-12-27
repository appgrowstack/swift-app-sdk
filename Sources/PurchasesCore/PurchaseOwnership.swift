import Foundation

public struct PurchaseRejection: Sendable, Hashable, Codable {
    static let final: Set<String> = ["purchase_gone", "test_store"]

    public let transaction: StoreTransaction
    public let reason: String
    public let person: String?
    public let accountID: String?
    public internal(set) var version: String?

    var isBlocked: Bool { version != nil }

    func isDue(_ current: String) -> Bool {
        version.map { $0 != current } == true && !Self.final.contains(reason)
    }
}

public struct PurchaseOwnership: Sendable, Hashable, Codable {
    public private(set) var person: String?
    public private(set) var unlinked: [StoreTransaction] = []
    public private(set) var linked: [String] = []
    public private(set) var waiting: [String: [StoreTransaction]] = [:]
    public private(set) var accountIDs: [String: String] = [:]
    public private(set) var asked: Set<String> = []
    public private(set) var askedWaiting: [String: Set<String>] = [:]
    public private(set) var rejected: [String: PurchaseRejection] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        person = try? values.decode(String.self, forKey: .person)
        unlinked = (try? values.decode([StoreTransaction].self, forKey: .unlinked)) ?? []
        linked = (try? values.decode([String].self, forKey: .linked)) ?? []
        waiting = (try? values.decode([String: [StoreTransaction]].self, forKey: .waiting)) ?? [:]
        accountIDs = (try? values.decode([String: String].self, forKey: .accountIDs)) ?? [:]
        asked = (try? values.decode(Set<String>.self, forKey: .asked)) ?? []
        askedWaiting = (try? values.decode([String: Set<String>].self, forKey: .askedWaiting)) ?? [:]
        rejected = (try? values.decode([String: PurchaseRejection].self, forKey: .rejected)) ?? [:]
    }

    func isBlocked(_ transaction: StoreTransaction) -> Bool {
        rejected[transaction.key]?.isBlocked == true
    }

    func isRefusedForGood(_ transaction: StoreTransaction) -> Bool {
        rejected[transaction.key].map { Self.isFinal($0) } == true
    }

    private static func isFinal(_ rejection: PurchaseRejection) -> Bool {
        PurchaseRejection.final.contains(rejection.reason)
    }

    mutating func retry(_ version: String, sendsUnlinked: Bool) -> [StoreTransaction] {
        var sendable: [StoreTransaction] = []
        for (key, rejection) in rejected.sorted(by: { $0.key < $1.key }) where rejection.isDue(version) {
            rejected[key]?.version = nil
            let transaction = rejection.transaction
            if let owner = rejection.person, owner != person {
                waiting[owner] = EntitlementResolver.merged((waiting[owner] ?? []) + [transaction])
            } else if rejection.person != nil || !sendsUnlinked {
                sendable.append(transaction)
            } else if !unlinked.contains(where: { $0.purchaseID == transaction.purchaseID }) {
                unlinked.append(transaction)
                accountIDs[transaction.purchaseID] = rejection.accountID
            }
        }
        return sendable
    }

    mutating func join(_ merged: Set<String>) -> [StoreTransaction] {
        let joined = waiting.filter { merged.contains($0.key) }
        waiting = waiting.filter { !merged.contains($0.key) }
        for person in merged { asked.formUnion(askedWaiting.removeValue(forKey: person) ?? []) }
        return joined.sorted { $0.key < $1.key }.flatMap(\.value)
    }

    mutating func become(_ next: String?, unsent: [StoreTransaction]) -> [StoreTransaction] {
        guard next != person else { return unsent }
        var sendable = unsent
        if let person {
            waiting[person] = unsent.isEmpty ? nil : EntitlementResolver.merged((waiting[person] ?? []) + unsent)
            askedWaiting[person] = asked.isEmpty ? nil : asked
            sendable = []
        }
        asked = next.flatMap { askedWaiting.removeValue(forKey: $0) } ?? []
        if let next {
            let signed = sendable.filter { !$0.signed.isEmpty }
            let ids = Set(signed.map(\.purchaseID))
            unlinked = unlinked.filter { !ids.contains($0.purchaseID) } + signed
            sendable = (waiting.removeValue(forKey: next) ?? []) + sendable.filter(\.signed.isEmpty)
            let remembered = Set(unlinked.map(\.purchaseID))
            accountIDs = accountIDs.filter { remembered.contains($0.key) }
        }
        person = next
        return EntitlementResolver.merged(sendable)
    }

    mutating func bought(_ transactions: [StoreTransaction], accountID: String) {
        for transaction in transactions { accountIDs[transaction.purchaseID] = accountID }
    }

    private func missing(_ owned: [StoreTransaction]) -> [StoreTransaction] {
        let returned = Set(owned.map(\.purchaseID))
        return unlinked.filter { !returned.contains($0.purchaseID) }
    }

    func asksAccount(owned: [StoreTransaction], catalog: PurchaseCatalog) -> Bool {
        (missing(owned).filter(catalog.isPass) + consumables(catalog)).contains { accountIDs[$0.purchaseID] != nil }
    }

    private func hasAnotherAccount(owned: [StoreTransaction], catalog: PurchaseCatalog, now: Date) -> Bool {
        let products = Set(owned.map(\.productID))
        let originals = Set(owned.map(\.originalID))
        return missing(owned).contains {
            !catalog.isPass($0) && !catalog.isConsumable($0) && !products.contains($0.productID) && !originals.contains($0.originalID) && $0.isActive(at: now)
        }
    }

    func usedUp(owned: [StoreTransaction], catalog: PurchaseCatalog, now: Date, accountID: String?) -> [StoreTransaction] {
        let accountChanged = hasAnotherAccount(owned: owned, catalog: catalog, now: now)
        return (missing(owned).filter(catalog.isPass) + consumables(catalog)).filter { transaction in
            guard let accountID, let buyer = accountIDs[transaction.purchaseID] else { return !accountChanged || catalog.isConsumable(transaction) }
            return buyer == accountID
        }
    }

    private func consumables(_ catalog: PurchaseCatalog) -> [StoreTransaction] {
        person == nil ? [] : unlinked.filter(catalog.isConsumable)
    }

    func hasAccepted(_ transaction: StoreTransaction) -> Bool {
        if linked.contains(transaction.purchaseID) { return true }
        return person == nil && rejected[transaction.key] == nil && unlinked.contains { $0.purchaseID == transaction.purchaseID }
    }

    func waitsForAnotherPerson(_ transaction: StoreTransaction) -> Bool {
        waiting.values.contains { $0.contains { $0.purchaseID == transaction.purchaseID } }
    }

    mutating func forgetEnded(owned: [StoreTransaction], catalog: PurchaseCatalog, now: Date) {
        claim(missing(owned).filter { !catalog.isPass($0) && !$0.isActive(at: now) })
    }

    mutating func claim(_ transactions: [StoreTransaction]) {
        let ids = Set(transactions.map(\.purchaseID))
        unlinked.removeAll { ids.contains($0.purchaseID) }
        accountIDs = accountIDs.filter { !ids.contains($0.key) }
    }

    mutating func ask(_ transactions: [StoreTransaction]) {
        asked.formUnion(transactions.map(\.key))
    }

    func isAsked(_ transaction: StoreTransaction) -> Bool {
        asked.contains(transaction.key)
    }

    mutating func reject(_ rejections: [RejectedTransaction], version: String) {
        for rejection in rejections {
            let transaction = rejection.transaction
            rejected[transaction.key] = PurchaseRejection(transaction: transaction, reason: rejection.reason, person: person,
                                                          accountID: accountIDs[transaction.purchaseID], version: version)
        }
        asked.subtract(rejections.map(\.transaction.key))
        claim(rejections.map(\.transaction))
    }

    mutating func accept(_ transactions: [StoreTransaction]) {
        let ids = Set(transactions.map(\.purchaseID))
        asked.subtract(transactions.map(\.key))
        for transaction in transactions { rejected[transaction.key] = nil }
        if person == nil {
            let known = Set(linked)
            unlinked = unlinked.filter { !ids.contains($0.purchaseID) }
                + transactions.filter { !$0.signed.isEmpty && !known.contains($0.purchaseID) }
        } else {
            linked = linked.filter { !ids.contains($0) } + ids.sorted()
            claim(transactions)
        }
    }

    mutating func forgetPurchases() {
        unlinked = []
        waiting = [:]
        accountIDs = [:]
        asked = []
        askedWaiting = [:]
        rejected = [:]
    }
}

extension PurchaseCatalog {
    func isPass(_ transaction: StoreTransaction) -> Bool {
        plan(productID: transaction.productID, basePlan: transaction.basePlan) == .pass
    }

    var sellsConsumables: Bool {
        allPackages.contains { $0.plan == .consumable }
    }

    func isConsumable(_ transaction: StoreTransaction) -> Bool {
        plan(productID: transaction.productID, basePlan: transaction.basePlan) == .consumable
    }
}
