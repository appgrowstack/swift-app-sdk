import SurfaceCore
import Foundation
import PurchasesCore
import RulesCore

public struct RemoteScreenFixture: Sendable, Hashable {
    public var langs: [String]
    public var region: String
    public var facts: [String: RemoteScreenFact]
    public var products: [RemoteScreenProduct]
    public var offer: Offer?
    public var closable: Bool?
    public var surface: ScreenSurface?

    public struct Offer: Sendable, Hashable {
        public var id: String
        public var state: OfferWindowState
        public var leftSeconds: Int

        public init(id: String, state: OfferWindowState, leftSeconds: Int) {
            self.id = id
            self.state = state
            self.leftSeconds = leftSeconds
        }
    }

    public init(langs: [String], region: String, facts: [String: RemoteScreenFact] = [:], products: [RemoteScreenProduct] = [],
                offer: Offer? = nil, closable: Bool? = nil, surface: ScreenSurface? = nil) {
        self.surface = surface
        self.offer = offer
        self.closable = closable
        self.langs = langs
        self.region = region
        self.facts = facts
        self.products = products
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let region = object["region"]?.string else { return nil }
        var facts: [String: RemoteScreenFact] = [:]
        for (name, value) in object["facts"]?.object ?? [:] {
            if let fact = Self.fact(value) { facts[name] = fact }
        }
        self.init(langs: object["langs"]?.array?.compactMap(\.string) ?? [], region: region, facts: facts,
                  products: object["products"]?.array?.compactMap(RemoteScreenProduct.init(json:)) ?? [],
                  offer: object["offer"]?.object.flatMap { offer in
                      guard let id = offer["id"]?.string, let state = offer["state"]?.string.flatMap(OfferWindowState.init(rawValue:)),
                            let left = offer["left_seconds"]?.int else { return nil }
                      return Offer(id: id, state: state, leftSeconds: left)
                  },
                  closable: object["closable"]?.bool, surface: object["surface"].flatMap(ScreenSurface.init(json:)))
    }

    static func fact(_ json: JSONValue) -> RemoteScreenFact? {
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

    public static func setup(screen: String, sha256: String, kind: RemoteScreenKind, fixture: RemoteScreenFixture, lang: String,
                             now: Date = Date()) -> RemoteScreenHostSetup {
        RemoteScreenHostSetup(
            plan: RemoteScreenPlan(screen: screen, sha256: sha256, kind: kind, placement: placement, campaign: placement, priceTier: nil,
                                   setVersion: 0, inlineHeight: isInline(kind) ? inlineHeight : nil),
            lang: lang, region: fixture.region, products: fixture.products, screenFacts: fixture.facts.keys.sorted(), facts: fixture.facts,
            offer: fixture.offer.map { RemoteScreenOffer(id: $0.id, state: $0.state, endsAt: now.addingTimeInterval(TimeInterval($0.leftSeconds))) },
            closable: fixture.closable, surface: fixture.surface)
    }
}

public struct RemoteScreenFixturePurchasing: StorePurchasing {
    public let fixture: RemoteScreenFixture

    public init(fixture: RemoteScreenFixture) {
        self.fixture = fixture
    }

    public func offering(_ id: OfferingID) async throws(PurchaseFailure) -> PurchaseOffering {
        let packages = fixture.products.map { $0.package(offering: id) }
        guard !packages.isEmpty else { throw .productNotFound }
        return PurchaseOffering(id: id, packages: packages)
    }

    public func purchase(_ package: PurchasePackage, option: PurchaseOption?) async -> PurchaseOutcome { .cancelled }
    public func restore() async -> RestoreOutcome { .nothingToRestore }
    public func currentTransactions() async -> [StoreTransaction] { [] }
    public func transactionUpdates() -> AsyncStream<StoreTransaction> { AsyncStream { $0.finish() } }
    public func finish(_ transaction: StoreTransaction) async {}
    public func storeEntitlement() async -> StoreEntitlement? { nil }
}

extension RemoteScreenProduct {
    public func package(offering: OfferingID) -> PurchasePackage {
        let plan: PurchasePlan = switch period {
        case .year: .annual
        case .month: .monthly
        case .week: .weekly
        case .lifetime: .lifetime
        case .pass: .pass
        }
        let length = passLength.map { length in
            PurchasePeriod(unit: PurchasePeriod.Unit(rawValue: length.unit.rawValue) ?? .day, value: length.count)
        }
        let intro = introOffer.map { offer in
            let mode: PurchaseIntroOffer.PaymentMode = switch offer.paymentMode {
            case .freeTrial: .freeTrial
            case .payUpFront: .payUpFront
            case .payAsYouGo: .payAsYouGo
            }
            return PurchaseIntroOffer(price: offer.price, period: PurchasePeriod(unit: PurchasePeriod.Unit(rawValue: offer.period.rawValue) ?? .day,
                                                                                 value: offer.periodCount),
                                      periodCount: offer.periodCount, cycles: offer.cycles, paymentMode: mode, renewalPrice: offer.renewalPrice)
        }
        return PurchasePackage(id: packageID, offering: offering, productID: productID, plan: plan, price: price, priceAmountMicros: priceAmountMicros,
                               currencyCode: currencyCode, passLength: length, introOffer: intro, introEligible: hasIntroOffer,
                               commitment: commitment.map {
                                   PurchaseCommitment(packageID: $0.packageID, price: $0.price, installments: $0.installments, totalPrice: $0.totalPrice)
                               })
    }
}
