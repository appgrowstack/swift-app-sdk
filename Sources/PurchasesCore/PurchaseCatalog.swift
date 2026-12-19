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

    public init(id: String, plan: PurchasePlan, ios: String? = nil, android: PurchaseAndroidProduct? = nil) {
        self.id = id
        self.plan = plan
        self.ios = ios
        self.android = android
    }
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
        return PurchaseCatalogPackage(id: id, plan: plan, ios: text(object["ios"]), android: android)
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

    public func plan(productID: String, basePlan: String? = nil) -> PurchasePlan? {
        let packages = allPackages
        if let basePlan, let found = packages.first(where: { $0.android?.product == productID && $0.android?.basePlan == basePlan }) {
            return found.plan
        }
        return packages.first { $0.ios == productID || $0.android?.product == productID }?.plan
    }

    public func owns(_ productID: String) -> Bool {
        iosProducts.contains(productID) || androidProducts.contains(productID)
    }
}

public enum PurchaseCatalogError: Error, Sendable, Hashable {
    case notAnObject
    case noOfferings
}
