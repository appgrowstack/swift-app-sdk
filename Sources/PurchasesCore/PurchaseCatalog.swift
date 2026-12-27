import Foundation

public struct PurchaseAndroidProduct: Sendable, Hashable {
    public let product: String
    public let basePlan: String?

    public init(product: String, basePlan: String? = nil) {
        self.product = product
        self.basePlan = basePlan
    }
}

public struct PurchaseCatalogPackage: Sendable, Hashable {
    public let id: String
    public let plan: PurchasePlan
    public let ios: String?
    public let android: PurchaseAndroidProduct?
    public let passLength: PurchasePeriod?

    public init(id: String, plan: PurchasePlan, ios: String? = nil, android: PurchaseAndroidProduct? = nil, passLength: PurchasePeriod? = nil) {
        self.id = id
        self.plan = plan
        self.ios = ios
        self.android = android
        self.passLength = passLength
    }

    func sells(_ productID: String) -> Bool { ios == productID || android?.product == productID }
}

public struct PurchaseCatalog: Sendable, Hashable {
    public static let empty = PurchaseCatalog(offerings: [:])

    public let offerings: [OfferingID: [PurchaseCatalogPackage]]
    public let entitlement: String?
    private let order: [OfferingID]

    public init(offerings: [OfferingID: [PurchaseCatalogPackage]], entitlement: String? = nil) {
        let kept = offerings.filter { $0.key.isValid }
        self.offerings = kept
        self.entitlement = entitlement
        self.order = kept.keys.sorted { ($0.rawValue == "default" ? 0 : 1, $0.rawValue) < ($1.rawValue == "default" ? 0 : 1, $1.rawValue) }
    }

    public init(json data: Data) throws(PurchaseCatalogError) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .notAnObject }
        try self.init(paywall: object)
    }

    public init(paywall object: [String: Any]) throws(PurchaseCatalogError) {
        guard let raw = object["offerings"] as? [String: Any] else { throw .noOfferings }
        var offerings: [OfferingID: [PurchaseCatalogPackage]] = [:]
        for (name, value) in raw {
            let id = OfferingID(name)
            guard id.isValid, let items = (value as? [String: Any])?["packages"] as? [Any] else { continue }
            offerings[id] = items.compactMap(Self.package)
        }
        self.init(offerings: offerings, entitlement: Self.text(object["entitlement"]))
    }

    private static func package(_ item: Any) -> PurchaseCatalogPackage? {
        guard let object = item as? [String: Any], let id = text(object["id"]),
              let plan = text(object["plan"]).flatMap(PurchasePlan.init(rawValue:)) else { return nil }
        let android = (object["android"] as? [String: Any]).flatMap { raw in
            text(raw["product"]).map { PurchaseAndroidProduct(product: $0, basePlan: text(raw["base_plan"])) }
        }
        return PurchaseCatalogPackage(id: id, plan: plan, ios: text(object["ios"]), android: android,
                                      passLength: plan == .pass ? length(object["pass_length"]) : nil)
    }

    private static func length(_ value: Any?) -> PurchasePeriod? {
        guard let object = value as? [String: Any], let unit = text(object["unit"]).flatMap(PurchasePeriod.Unit.init(rawValue:)),
              let count = (object["count"] as? NSNumber)?.intValue, count > 0 else { return nil }
        return PurchasePeriod(unit: unit, value: count)
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    public func packages(_ id: OfferingID) -> [PurchaseCatalogPackage]? {
        offerings[id]
    }

    public var allPackages: [PurchaseCatalogPackage] {
        order.flatMap { offerings[$0] ?? [] }
    }

    public var iosProducts: Set<String> {
        Set(allPackages.compactMap(\.ios))
    }

    public var androidProducts: Set<String> {
        Set(allPackages.compactMap { $0.android?.product })
    }

    public func passLength(productID: String) -> PurchasePeriod? {
        allPackages.first { $0.plan == .pass && $0.passLength != nil && $0.sells(productID) }?.passLength
    }

    public func plan(productID: String, basePlan: String? = nil) -> PurchasePlan? {
        let packages = allPackages.filter { $0.sells(productID) }
        if let basePlan, let found = packages.first(where: { $0.android?.product == productID && $0.android?.basePlan == basePlan }) {
            return found.plan
        }
        let plans = Set(packages.map(\.plan))
        return plans.count == 1 ? plans.first : nil
    }

    public func end(productID: String, basePlan: String? = nil, purchasedAt: Date?, expiresAt: Date?) -> PurchaseEnd {
        if let expiresAt { return .at(expiresAt) }
        guard plan(productID: productID, basePlan: basePlan)?.needsKnownEnd == true else { return .never }
        guard let length = passLength(productID: productID), let purchasedAt else { return .unknown }
        return .at(length.end(from: purchasedAt))
    }

    public func dated(_ transaction: StoreTransaction) -> StoreTransaction? {
        switch end(productID: transaction.productID, basePlan: transaction.basePlan, purchasedAt: transaction.purchasedAt,
                   expiresAt: transaction.expiresAt) {
        case .never: transaction
        case .at(let date): transaction.expiring(at: date)
        case .unknown: nil
        }
    }

    public func dated(_ transactions: [StoreTransaction]) -> [StoreTransaction] {
        var seen: Set<String> = []
        let owned = transactions.filter { seen.insert($0.key).inserted && !isConsumable($0) }
        let passes = owned.filter { $0.expiresAt == nil && plan(productID: $0.productID, basePlan: $0.basePlan) == .pass }
        let ends = PurchasedPass.ends(of: passes.map {
            PurchasedPass(id: $0.originalID, length: passLength(productID: $0.productID), purchasedAt: $0.purchasedAt, isRevoked: $0.revokedAt != nil)
        })
        let stacked = zip(passes, ends).compactMap { pass, end in end.map(pass.expiring) }
        return owned.filter { !passes.contains($0) } + stacked
    }

    package func passProblem(readsPassLengths: Bool) -> String? {
        let passes = Set(allPackages.filter { $0.plan == .pass }.compactMap(\.ios)).sorted()
        let endless = readsPassLengths ? passes.filter { passLength(productID: $0) == nil } : passes
        guard !endless.isEmpty else { return nil }
        let remedy = readsPassLengths
            ? "Write pass_length on them in the paywall of the manifest."
            : "RevenueCatPurchasing does not read the length of a pass. Use Purchasing.storeKit and write pass_length in the paywall of the manifest."
        return "These passes never become Premium, because the SDK does not know when they end: \(endless.joined(separator: ", ")). \(remedy)"
    }

    package func assertPassesEnd(readsPassLengths: Bool) {
        assert(passProblem(readsPassLengths: readsPassLengths) == nil, passProblem(readsPassLengths: readsPassLengths) ?? "")
    }

    public func owns(_ productID: String) -> Bool {
        iosProducts.contains(productID) || androidProducts.contains(productID)
    }
}

package struct PurchasedPass: Sendable, Hashable {
    let id: String
    let length: PurchasePeriod?
    let purchasedAt: Date
    let isRevoked: Bool

    package init(id: String, length: PurchasePeriod?, purchasedAt: Date, isRevoked: Bool) {
        self.id = id
        self.length = length
        self.purchasedAt = purchasedAt
        self.isRevoked = isRevoked
    }

    package static func ends(of passes: [PurchasedPass]) -> [Date?] {
        var ends = [Date?](repeating: nil, count: passes.count)
        var last = Date.distantPast
        for index in passes.indices.sorted(by: { (passes[$0].purchasedAt, passes[$0].id) < (passes[$1].purchasedAt, passes[$1].id) }) {
            let pass = passes[index]
            guard let length = pass.length, !pass.isRevoked else { continue }
            last = length.end(from: max(last, pass.purchasedAt))
            ends[index] = last
        }
        return ends
    }
}

public enum PurchaseEnd: Sendable, Hashable {
    case never
    case at(Date)
    case unknown
}

public enum PurchaseCatalogError: Error, Sendable, Hashable {
    case notAnObject
    case noOfferings
}
