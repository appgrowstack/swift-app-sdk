import Foundation

public struct RemoteScreenFixture: Sendable, Hashable {
    public var langs: [String]
    public var region: String
    public var facts: [String: RemoteScreenFact]
    public var products: [RemoteScreenProduct]

    public init(langs: [String], region: String, facts: [String: RemoteScreenFact] = [:], products: [RemoteScreenProduct] = []) {
        self.langs = langs
        self.region = region
        self.facts = facts
        self.products = products
    }

    public init?(json: ScreenJSON) {
        guard let object = json.object, let region = object["region"]?.string else { return nil }
        var facts: [String: RemoteScreenFact] = [:]
        for (name, value) in object["facts"]?.object?.entries ?? [] {
            if let fact = Self.fact(value) { facts[name] = fact }
        }
        self.init(langs: object["langs"]?.array?.compactMap(\.string) ?? [], region: region, facts: facts,
                  products: object["products"]?.array?.compactMap(RemoteScreenProduct.init(json:)) ?? [])
    }

    static func fact(_ json: ScreenJSON) -> RemoteScreenFact? {
        switch json {
        case .string(let value): .string(value)
        case .int(let value): .int(value)
        case .double(let value): .double(value)
        case .bool(let value): .bool(value)
        default: nil
        }
    }
}

public enum RemoteScreenFixtureSetup {
    public static let placement = "preview"
    public static let inlineHeight: ClosedRange<Double> = 48...360

    public static func isInline(_ kind: RemoteScreenKind) -> Bool {
        kind == .card || kind == .banner
    }

    public static func setup(screen: String, sha256: String, kind: RemoteScreenKind, fixture: RemoteScreenFixture, lang: String) -> RemoteScreenHostSetup {
        RemoteScreenHostSetup(
            plan: RemoteScreenPlan(screen: screen, sha256: sha256, kind: kind, placement: placement, campaign: placement, priceTier: nil,
                                   setVersion: 0, inlineHeight: isInline(kind) ? inlineHeight : nil),
            lang: lang, region: fixture.region, products: fixture.products, screenFacts: fixture.facts.keys.sorted(), facts: fixture.facts)
    }
}

public struct RemoteScreenFixturePurchasing: RemoteScreenPurchasing {
    public let fixture: RemoteScreenFixture

    public init(fixture: RemoteScreenFixture) {
        self.fixture = fixture
    }

    @MainActor public func products(offering: String?) async -> [RemoteScreenProduct] { fixture.products }
    @MainActor public func purchase(packageID: String, offering: String?) async -> RemoteScreenPurchaseResult { .cancelled }
    @MainActor public func restore() async -> RemoteScreenRestoreResult { .nothing }
}
