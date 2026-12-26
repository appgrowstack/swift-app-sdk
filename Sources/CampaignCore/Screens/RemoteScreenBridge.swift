import Foundation
import RulesCore
import SurfaceCore

public struct RemoteScreenIntroOffer: Sendable, Hashable {
    public enum Period: String, Sendable, Hashable {
        case day, week, month, year
    }

    public enum PaymentMode: String, Sendable, Hashable {
        case freeTrial = "free_trial"
        case payUpFront = "pay_up_front"
        case payAsYouGo = "pay_as_you_go"
    }

    public let price: String
    public let period: Period
    public let periodCount: Int
    public let cycles: Int
    public let paymentMode: PaymentMode
    public let renewalPrice: String

    public init(price: String, period: Period, periodCount: Int = 1, cycles: Int = 1, paymentMode: PaymentMode, renewalPrice: String) {
        self.price = price
        self.period = period
        self.periodCount = max(1, periodCount)
        self.cycles = max(1, cycles)
        self.paymentMode = paymentMode
        self.renewalPrice = renewalPrice
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let price = object["price"]?.string, let period = object["period"]?.string.flatMap(Period.init(rawValue:)),
              let periodCount = object["period_count"]?.int, let cycles = object["cycles"]?.int,
              let paymentMode = object["payment_mode"]?.string.flatMap(PaymentMode.init(rawValue:)), let renewalPrice = object["renewal_price"]?.string
        else { return nil }
        self.init(price: price, period: period, periodCount: periodCount, cycles: cycles, paymentMode: paymentMode, renewalPrice: renewalPrice)
    }

    public var json: JSONValue {
        .object([
            "price": .string(price), "period": .string(period.rawValue), "period_count": .int(periodCount), "cycles": .int(cycles),
            "payment_mode": .string(paymentMode.rawValue), "renewal_price": .string(renewalPrice),
        ])
    }
}

public struct RemoteScreenCommitment: Sendable, Hashable {
    public let packageID: String
    public let price: String
    public let installments: Int
    public let totalPrice: String

    public init(packageID: String, price: String, installments: Int, totalPrice: String) {
        self.packageID = packageID
        self.price = price
        self.installments = max(1, installments)
        self.totalPrice = totalPrice
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let packageID = object["package_id"]?.string, let price = object["price"]?.string,
              let installments = object["installments"]?.int, let totalPrice = object["total_price"]?.string
        else { return nil }
        self.init(packageID: packageID, price: price, installments: installments, totalPrice: totalPrice)
    }

    public var json: JSONValue {
        .object([
            "package_id": .string(packageID), "price": .string(price), "period": .string("month"), "installments": .int(installments),
            "total_price": .string(totalPrice),
        ])
    }
}

public struct RemoteScreenPassLength: Sendable, Hashable {
    public enum Unit: String, Sendable, Hashable {
        case day, week, month, year

        var days: Int {
            switch self {
            case .day: 1
            case .week: 7
            case .month: 30
            case .year: 365
            }
        }
    }

    public let unit: Unit
    public let count: Int

    public init(unit: Unit, count: Int) {
        self.unit = unit
        self.count = max(1, count)
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let unit = object["unit"]?.string.flatMap(Unit.init(rawValue:)), let count = object["count"]?.int,
              count >= 1 else { return nil }
        self.init(unit: unit, count: count)
    }

    public var days: Int { unit.days * count }

    public var json: JSONValue {
        .object(["unit": .string(unit.rawValue), "count": .int(count)])
    }
}

public struct RemoteScreenProduct: Sendable, Hashable {
    public enum Period: String, Sendable, Hashable {
        case week, month, year, lifetime, pass

        public func days(pass length: RemoteScreenPassLength?) -> Int? {
            switch self {
            case .week: 7
            case .month: 30
            case .year: 365
            case .lifetime: nil
            case .pass: length?.days
            }
        }
    }

    public let packageID: String
    public let productID: String
    public let price: String
    public let pricePerMonth: String?
    public let pricePerDay: String?
    public let priceAmountMicros: Int?
    public let currencyCode: String?
    public let period: Period
    public let passLength: RemoteScreenPassLength?
    public let hasIntroOffer: Bool
    public let introOffer: RemoteScreenIntroOffer?
    public let commitment: RemoteScreenCommitment?

    public init(packageID: String, productID: String, price: String, pricePerMonth: String? = nil, pricePerDay: String? = nil, period: Period,
                passLength: RemoteScreenPassLength? = nil, hasIntroOffer: Bool = false, introOffer: RemoteScreenIntroOffer? = nil,
                commitment: RemoteScreenCommitment? = nil) {
        self.init(packageID: packageID, productID: productID, price: price, pricePerMonth: pricePerMonth, pricePerDay: pricePerDay,
                  priceAmountMicros: nil, currencyCode: nil, period: period, passLength: passLength, hasIntroOffer: hasIntroOffer,
                  introOffer: introOffer, commitment: commitment)
    }

    init(packageID: String, productID: String, price: String, pricePerMonth: String?, pricePerDay: String?,
         priceAmountMicros: Int?, currencyCode: String?, period: Period,
         passLength: RemoteScreenPassLength?, hasIntroOffer: Bool, introOffer: RemoteScreenIntroOffer?,
         commitment: RemoteScreenCommitment?) {
        self.packageID = packageID
        self.productID = productID
        self.price = price
        self.pricePerMonth = pricePerMonth
        self.pricePerDay = pricePerDay
        let code = currencyCode.flatMap(Self.currency)
        let amount = code == nil ? nil : priceAmountMicros.flatMap { $0 >= 0 ? $0 : nil }
        self.priceAmountMicros = amount
        self.currencyCode = amount == nil ? nil : code
        self.period = period
        self.passLength = period == .pass ? passLength : nil
        self.hasIntroOffer = hasIntroOffer
        self.introOffer = introOffer
        self.commitment = commitment
    }

    public func sells(_ packageID: String) -> Bool {
        packageID == self.packageID || packageID == commitment?.packageID
    }

    public func with(commitment: RemoteScreenCommitment?) -> RemoteScreenProduct {
        RemoteScreenProduct(
            packageID: packageID, productID: productID, price: price, pricePerMonth: pricePerMonth, pricePerDay: pricePerDay,
            priceAmountMicros: priceAmountMicros, currencyCode: currencyCode, period: period,
            passLength: passLength, hasIntroOffer: hasIntroOffer, introOffer: introOffer, commitment: commitment)
    }

    public func with(priceAmountMicros: Int?, currencyCode: String?) -> RemoteScreenProduct {
        RemoteScreenProduct(
            packageID: packageID, productID: productID, price: price, pricePerMonth: pricePerMonth, pricePerDay: pricePerDay,
            priceAmountMicros: priceAmountMicros, currencyCode: currencyCode, period: period,
            passLength: passLength, hasIntroOffer: hasIntroOffer, introOffer: introOffer, commitment: commitment)
    }

    static func currency(_ code: String) -> String? {
        code.count == 3 && code.allSatisfy({ $0.isASCII && $0.isUppercase }) ? code : nil
    }

    public static func micros(_ amount: Decimal) -> Int {
        var scaled = amount * 1_000_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    public init?(json: JSONValue) {
        guard let object = json.object, let packageID = object["package_id"]?.string, let productID = object["product_id"]?.string,
              let price = object["price"]?.string, let period = object["period"]?.string.flatMap(Period.init(rawValue:)) else { return nil }
        self.init(packageID: packageID, productID: productID, price: price, pricePerMonth: object["price_per_month"]?.string,
                  pricePerDay: object["price_per_day"]?.string,
                  priceAmountMicros: object["price_amount_micros"]?.int, currencyCode: object["currency_code"]?.string, period: period,
                  passLength: object["pass_length"].flatMap(RemoteScreenPassLength.init(json:)),
                  hasIntroOffer: object["has_intro_offer"]?.bool ?? false,
                  introOffer: object["intro_offer"].flatMap(RemoteScreenIntroOffer.init(json:)),
                  commitment: object["commitment"].flatMap(RemoteScreenCommitment.init(json:)))
    }

    public var json: JSONValue {
        var out: [String: JSONValue] = ["package_id": .string(packageID), "product_id": .string(productID), "price": .string(price)]
        if let pricePerMonth { out["price_per_month"] = .string(pricePerMonth) }
        if let pricePerDay { out["price_per_day"] = .string(pricePerDay) }
        if let priceAmountMicros, let currencyCode {
            out["price_amount_micros"] = .int(priceAmountMicros)
            out["currency_code"] = .string(currencyCode)
        }
        out["period"] = .string(period.rawValue)
        if let passLength { out["pass_length"] = passLength.json }
        out["has_intro_offer"] = .bool(hasIntroOffer)
        if let introOffer { out["intro_offer"] = introOffer.json }
        if let commitment { out["commitment"] = commitment.json }
        return .object(out)
    }

    public var plan: String {
        switch period {
        case .year: "yearly"
        case .month: "monthly"
        case .week: "weekly"
        case .lifetime: "lifetime"
        case .pass: "pass"
        }
    }
}

public enum RemoteScreenPurchaseResult: String, Sendable, Hashable {
    case purchased, cancelled, pending, failed
}

public enum RemoteScreenRestoreResult: String, Sendable, Hashable {
    case restored, nothing, failed
}

public struct RemoteScreenAppAction: Sendable {
    public let name: String
    public let args: [String: RemoteScreenActionArg]
    public let run: @MainActor @Sendable ([String: JSONValue]) async -> Void

    public init(_ name: String, args: [String: RemoteScreenActionArg] = [:], run: @escaping @MainActor @Sendable ([String: JSONValue]) async -> Void) {
        self.name = name
        self.args = args
        self.run = run
    }
}

public struct RemoteScreenApply: Sendable, Hashable {
    public let name: String
    public let args: [String: JSONValue]
    public let before: [String: JSONValue]
    public let tap: Int

    public init(name: String, args: [String: JSONValue], before: [String: JSONValue] = [:], tap: Int = 1) {
        self.name = name
        self.args = args
        self.before = before
        self.tap = tap
    }
}

public enum RemoteScreenApplyResult: String, Sendable, Hashable, CaseIterable {
    case done, refused, failed
}

public struct RemoteScreenAppApply: Sendable {
    public let name: String
    public let args: [String: RemoteScreenActionArg]
    public let run: @MainActor @Sendable (RemoteScreenApply) async -> RemoteScreenApplyResult

    public init(_ name: String, args: [String: RemoteScreenActionArg],
                run: @escaping @MainActor @Sendable (RemoteScreenApply) async -> RemoteScreenApplyResult) {
        self.name = name
        self.args = args
        self.run = run
    }
}

public struct RemoteScreenActionArg: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case string, int, number, bool
    }

    public let kind: Kind
    public let required: Bool

    public init(_ kind: Kind, required: Bool = false) {
        self.kind = kind
        self.required = required
    }

    func fits(_ value: JSONValue) -> Bool {
        switch kind {
        case .string: value.string != nil
        case .int: value.number != nil && value.int != nil
        case .number: value.number != nil
        case .bool: value.bool != nil
        }
    }
}

public enum RemoteScreenHaptic: String, Sendable, Hashable, CaseIterable {
    case selection, success, light
}

public enum RemoteScreenBridgeError: String, Sendable, Hashable, CaseIterable {
    case badMessage = "bad_message"
    case unknownMethod = "unknown_method"
    case badArgs = "bad_args"
    case notInOffering = "not_in_offering"
    case unknownAction = "unknown_action"
    case hostNotAllowed = "host_not_allowed"
    case unknownHaptic = "unknown_haptic"
    case badTrack = "bad_track"
    case closed
    case unknownStep = "unknown_step"
}

public struct RemoteScreenPlan: Sendable, Hashable {
    public var screen: String
    public var sha256: String
    public var kind: RemoteScreenKind
    public var placement: String
    public var source: String
    public var campaign: String
    public var priceTier: String?
    public var setVersion: Int
    public var inlineHeight: ClosedRange<Double>?
    public var paywall: RemoteScreenPaywallContext?

    public init(screen: String, sha256: String, kind: RemoteScreenKind, placement: String, source: String? = nil, campaign: String,
                priceTier: String? = nil, setVersion: Int = 0, inlineHeight: ClosedRange<Double>? = nil, paywall: RemoteScreenPaywallContext? = nil) {
        self.paywall = paywall
        self.screen = screen
        self.sha256 = sha256
        self.kind = kind
        self.placement = placement
        self.source = source ?? placement
        self.campaign = campaign
        self.priceTier = priceTier
        self.setVersion = setVersion
        self.inlineHeight = inlineHeight
    }

    public init(_ request: RemoteScreenRequest) {
        self.init(screen: request.screen.id, sha256: request.screen.sha256, kind: request.screen.kind, placement: request.placement,
                  source: request.source, campaign: request.campaign ?? "", priceTier: request.priceTier, setVersion: request.setVersion,
                  inlineHeight: request.inlineHeight, paywall: request.paywall)
    }
}

public struct RemoteScreenFlowStep: Sendable, Hashable {
    public static let sdkResults: Set<String> = ["close", "purchased", "restored", "failed", "expired"]

    public var next: Set<String>
    public var offerBanner: Bool

    public init(next: Set<String>, offerBanner: Bool = false) {
        self.next = next
        self.offerBanner = offerBanner
    }
}

public struct RemoteScreenOffer: Sendable, Hashable {
    public var id: String
    public var state: OfferWindowState
    public var endsAt: Date

    public init(id: String, state: OfferWindowState, endsAt: Date) {
        self.id = id
        self.state = state
        self.endsAt = endsAt
    }

    public init(_ window: OfferWindow, at now: Date) {
        self.init(id: window.offerID, state: window.state(at: now), endsAt: window.endsAt)
    }

    public init?(json: JSONValue?) {
        guard let object = json?.object, let id = object["id"]?.string,
              let state = object["state"]?.string.flatMap(OfferWindowState.init(rawValue:)),
              let endsAt = object["ends_at"]?.string.flatMap({ try? Date($0, strategy: Self.format) }) else { return nil }
        self.init(id: id, state: state, endsAt: endsAt)
    }

    static let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    public var json: JSONValue {
        .object(["id": .string(id), "state": .string(state.rawValue), "ends_at": .string(endsAt.formatted(Self.format))])
    }
}

public struct RemoteScreenHostSetup: Sendable {
    public var plan: RemoteScreenPlan
    public var step: RemoteScreenFlowStep?
    public var lang: String
    public var region: String
    public var actions: [String: [String: RemoteScreenActionArg]]
    public var applies: [String: [String: RemoteScreenActionArg]]
    public var urlHosts: Set<String>
    public var products: [RemoteScreenProduct]
    public var screenFacts: [String]
    public var facts: [String: RemoteScreenFact]
    public var offer: RemoteScreenOffer?
    public var closable: Bool?
    public var surface: ScreenSurface?

    public init(plan: RemoteScreenPlan, lang: String, region: String, actions: [String: [String: RemoteScreenActionArg]] = [:],
                urlHosts: Set<String> = [], products: [RemoteScreenProduct] = [], screenFacts: [String] = [],
                facts: [String: RemoteScreenFact] = [:], step: RemoteScreenFlowStep? = nil, offer: RemoteScreenOffer? = nil,
                closable: Bool? = nil, surface: ScreenSurface? = nil, applies: [String: [String: RemoteScreenActionArg]] = [:]) {
        self.applies = applies
        self.offer = offer
        self.closable = closable
        self.surface = surface
        self.plan = plan
        self.step = step
        self.lang = lang
        self.region = region
        self.actions = actions
        self.urlHosts = Set(urlHosts.map { $0.lowercased() })
        self.products = products
        self.screenFacts = screenFacts
        self.facts = facts
    }

    public var context: JSONValue {
        var facts: [String: JSONValue] = [:]
        for name in screenFacts { facts[name] = self.facts[name]?.json }
        var context: [String: JSONValue] = [
            "lang": .string(lang), "region": .string(region), "facts": .object(facts), "products": .array(products.map(\.json)),
            "placement": .string(plan.placement), "screen": .string(plan.screen),
        ]
        context["offer"] = offer?.json
        context["closable"] = closable.map(JSONValue.bool)
        context["surface"] = surface?.json
        return .object(context)
    }
}

public enum RemoteScreenHostPhase: String, Sendable, Hashable {
    case loading, shown, closed, failed

    public var isDone: Bool { self == .closed || self == .failed }
}

public struct RemoteScreenHostState: Sendable, Hashable {
    public var phase: RemoteScreenHostPhase
    public var startedAtMs: Int
    public var shownAtMs: Int?
    public var doneTaps: Set<Int>

    public init(phase: RemoteScreenHostPhase = .loading, startedAtMs: Int = 0, shownAtMs: Int? = nil, doneTaps: Set<Int> = []) {
        self.doneTaps = doneTaps
        self.phase = phase
        self.startedAtMs = startedAtMs
        self.shownAtMs = shownAtMs
    }
}

public enum RemoteScreenHostInput: Sendable, Hashable {
    case message(atMs: Int, String)
    case tick(atMs: Int)
    case nativeClose(atMs: Int, how: RemoteScreenCloseHow)
    case update(atMs: Int, facts: [String: RemoteScreenFact], products: [RemoteScreenProduct])
    case surface(atMs: Int, ScreenSurface, turn: Int? = nil)
    case reset(atMs: Int)
}

public enum RemoteScreenHostPush: Sendable, Hashable {
    case update(JSONValue)
    case surface(ScreenSurface, turn: Int? = nil)
    case reset

    public var json: JSONValue {
        switch self {
        case .update(let context): .object(["push": .string("update"), "context": context])
        case .surface(let arrived, let turn):
            .object(["push": .string("surface"), "state": .string(arrived.state.rawValue), "operations": .array(arrived.operations)]
                .merging(turn.map { ["turn": .int($0)] } ?? [:]) { own, _ in own })
        case .reset: .object(["push": .string("reset")])
        }
    }
}

public enum RemoteScreenHostEffect: Sendable, Hashable {
    case show(height: Double?)
    case purchase(packageID: String)
    case restore
    case close(RemoteScreenCloseHow)
    case action(name: String, args: [String: JSONValue])
    case openURL(String)
    case haptic(RemoteScreenHaptic)
    case fallback(RemoteScreenFailure)
    case next(String)
    case openOffer
    case report(turn: Int?)
    case turn(n: Int, step: String, answers: [String: JSONValue])
    case apply(RemoteScreenApply)

    var isTurn: Bool { if case .turn = self { true } else { false } }

    public var waitsForSight: Bool {
        switch self {
        case .action, .openURL, .haptic, .report, .turn: true
        case .show, .purchase, .restore, .close, .fallback, .next, .openOffer, .apply: false
        }
    }

    public var json: JSONValue {
        switch self {
        case .show(let height): .object(["do": .string("show"), "height": height.map(JSONValue.double) ?? .null])
        case .purchase(let id): .object(["do": .string("purchase"), "package_id": .string(id)])
        case .restore: .object(["do": .string("restore")])
        case .close(let how): .object(["do": .string("close"), "how": .string(how.rawValue)])
        case .action(let name, let args): .object(["do": .string("action"), "name": .string(name), "args": .object(args)])
        case .openURL(let url): .object(["do": .string("open_url"), "url": .string(url)])
        case .haptic(let kind): .object(["do": .string("haptic"), "kind": .string(kind.rawValue)])
        case .fallback(let reason): .object(["do": .string("fallback"), "reason": .string(reason.rawValue)])
        case .next(let name): .object(["do": .string("next"), "name": .string(name)])
        case .openOffer: .object(["do": .string("open_offer")])
        case .report(let turn): .object(["do": .string("report")].merging(turn.map { ["n": .int($0)] } ?? [:]) { own, _ in own })
        case .turn(let n, let step, let answers):
            .object(["do": .string("turn"), "n": .int(n), "step": .string(step), "answers": .object(answers)])
        case .apply(let apply):
            .object(["do": .string("apply"), "name": .string(apply.name), "args": .object(apply.args), "before": .object(apply.before),
                     "tap": .int(apply.tap)])
        }
    }
}

public enum RemoteScreenStoreCall: Sendable, Hashable {
    case purchase(id: Int, packageID: String)
    case restore(id: Int)
}

public struct RemoteScreenApplyCall: Sendable, Hashable {
    public let id: Int
    public let apply: RemoteScreenApply
}

public enum RemoteScreenStoreAnswer: Sendable, Hashable {
    case purchase(RemoteScreenPurchaseResult)
    case restore(RemoteScreenRestoreResult)
}

public struct RemoteScreenHostStep: Sendable {
    public var setup: RemoteScreenHostSetup?
    public var state: RemoteScreenHostState
    public var reply: String?
    public var push: RemoteScreenHostPush?
    public var effects: [RemoteScreenHostEffect]
    public var events: [RemoteScreenEvent]
    public var waiting: RemoteScreenStoreCall?
    public var applying: RemoteScreenApplyCall?

    init(state: RemoteScreenHostState, reply: String? = nil, effects: [RemoteScreenHostEffect] = [], events: [RemoteScreenEvent] = [],
         waiting: RemoteScreenStoreCall? = nil, applying: RemoteScreenApplyCall? = nil, setup: RemoteScreenHostSetup? = nil,
         push: RemoteScreenHostPush? = nil) {
        self.applying = applying
        self.setup = setup
        self.push = push
        self.state = state
        self.reply = reply
        self.effects = effects
        self.events = events
        self.waiting = waiting
    }
}

package enum RemoteScreenHostRules {
    public static let readyTimeoutMs = 1500
    public static let answeringMs = 30 * 60 * 1000
    public static let trackMaxProps = 5
    public static let trackMaxPropBytes = 64
    public static let trackReservedProps: Set<String> = ["screen", "action"]
    public static let methods: Set<String> = ["ready", "purchase", "restore", "close", "action", "openURL", "haptic", "track", "next", "openOffer",
                                              "report", "turn", "apply"]

    public static func step(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, _ input: RemoteScreenHostInput) -> RemoteScreenHostStep {
        switch input {
        case .tick(let at):
            guard state.phase == .loading, at - state.startedAtMs >= readyTimeoutMs else { return .init(state: state) }
            return fail(setup, state, .timeout)
        case .update(_, let facts, let products):
            var next = setup
            next.facts = facts
            next.products = products
            guard state.phase == .loading || state.phase == .shown else { return .init(state: state, setup: next) }
            return .init(state: state, setup: next, push: .update(next.context))
        case .surface(_, let arrived, let turn):
            guard let surface = setup.surface?.adding(arrived, turn: turn) else { return .init(state: state) }
            var next = setup
            next.surface = surface
            return .init(state: state, setup: next, push: state.phase.isDone ? nil : .surface(arrived, turn: turn))
        case .reset(let at):
            guard state.phase == .closed else { return .init(state: state) }
            var next = setup
            next.surface?.turns = [:]
            return .init(state: .init(phase: .loading, startedAtMs: at), setup: next, push: .reset)
        case .nativeClose(let at, let how):
            guard !state.phase.isDone else { return .init(state: state) }
            return closed(setup, state, at: at, how: how)
        case .message(let at, let text):
            return message(setup, state, at: at, text: text)
        }
    }

    public static func fail(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, _ reason: RemoteScreenFailure) -> RemoteScreenHostStep {
        guard state.phase == .loading else { return .init(state: state) }
        return .init(state: .init(phase: .failed, startedAtMs: state.startedAtMs, shownAtMs: state.shownAtMs, doneTaps: state.doneTaps), effects: [.fallback(reason)],
                     events: [.failed(screen: setup.plan.screen, reason: reason)])
    }

    public static func settle(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, _ call: RemoteScreenStoreCall,
                              _ answer: RemoteScreenStoreAnswer, at: Int) -> RemoteScreenHostStep {
        let id: Int
        switch call {
        case .purchase(let callID, _): id = callID
        case .restore(let callID): id = callID
        }
        let result: String
        let done: Bool
        switch answer {
        case .purchase(let value): result = value.rawValue; done = value == .purchased
        case .restore(let value): result = value.rawValue; done = value == .restored
        }
        let text = reply(id, result: .string(result))
        guard done, !state.phase.isDone else { return .init(state: state, reply: text) }
        var step = closed(setup, state, at: at, how: .purchased)
        step.reply = text
        return step
    }

    public static func settle(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, _ call: RemoteScreenApplyCall,
                              _ result: RemoteScreenApplyResult) -> RemoteScreenHostStep {
        var next = state
        if result == .done { next.doneTaps.insert(call.apply.tap) }
        let event = RemoteScreenEvent(name: "screen_action", props: [
            "screen": .string(setup.plan.screen), "action": .string("apply"), "apply": .string(call.apply.name), "result": .string(result.rawValue),
        ])
        return .init(state: next, reply: reply(call.id, result: .string(result.rawValue)), events: [event])
    }

    static func closed(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, at: Int, how: RemoteScreenCloseHow) -> RemoteScreenHostStep {
        let seconds = state.shownAtMs.map { max(0, Int((Double(at - $0) / 1000).rounded(.down))) } ?? 0
        let events: [RemoteScreenEvent] = state.phase == .shown ? [.closed(screen: setup.plan.screen, seconds: seconds, how: how)] : []
        return .init(state: .init(phase: .closed, startedAtMs: state.startedAtMs, shownAtMs: state.shownAtMs, doneTaps: state.doneTaps), effects: [.close(how)], events: events)
    }

    static func reply(_ id: Int?, result: JSONValue) -> String {
        JSONValue.object(["id": id.map(JSONValue.int) ?? .null, "ok": .bool(true), "result": result]).text
    }

    static func reply(_ id: Int?, error: RemoteScreenBridgeError) -> String {
        JSONValue.object(["id": id.map(JSONValue.int) ?? .null, "ok": .bool(false), "error": .string(error.rawValue)]).text
    }

    private enum Outcome {
        case ok(RemoteScreenHostStep, result: JSONValue)
        case refused(RemoteScreenBridgeError)
    }

    private static func message(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, at: Int, text: String) -> RemoteScreenHostStep {
        guard let value = JSONValue.parse(Data(text.utf8)), let object = value.object else {
            return .init(state: state, reply: reply(nil, error: .badMessage))
        }
        let id = object["id"].flatMap { $0.number != nil ? $0.int : nil }.flatMap { $0 >= 1 ? $0 : nil }
        let args = present(object["args"]) ?? .object([:])
        guard let id, let method = object["method"]?.string, let args = args.object else {
            return .init(state: state, reply: reply(id, error: .badMessage))
        }
        if state.phase.isDone { return .init(state: state, reply: reply(id, error: .closed)) }
        guard methods.contains(method) else { return .init(state: state, reply: reply(id, error: .unknownMethod)) }
        switch outcome(setup, state, at: at, id: id, method: method, args: args) {
        case .refused(let error):
            return .init(state: state, reply: reply(id, error: error))
        case .ok(var step, let result):
            if step.waiting == nil, step.applying == nil { step.reply = reply(id, result: result) }
            return step
        }
    }

    private static func present(_ value: JSONValue?) -> JSONValue? {
        guard let value, !value.isNull else { return nil }
        return value
    }

    private static let nameCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789_")

    private static func isName(_ text: String) -> Bool {
        (1...40).contains(text.count) && text.allSatisfy(nameCharacters.contains)
    }

    private static let stepResultCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789_")

    private static func isStepResult(_ text: String) -> Bool {
        guard let first = text.first, ("a"..."z").contains(first), text.count <= 32 else { return false }
        return text.allSatisfy(stepResultCharacters.contains)
    }

    private static func outcome(_ setup: RemoteScreenHostSetup, _ state: RemoteScreenHostState, at: Int, id: Int, method: String,
                                args: [String: JSONValue]) -> Outcome {
        let same = RemoteScreenHostStep(state: state)
        switch method {
        case "ready":
            guard state.phase == .loading else { return .ok(same, result: .null) }
            let asked = args["height"]
            if let asked, asked.number.map({ $0 < 0 }) ?? true { return .refused(.badArgs) }
            let height = setup.plan.inlineHeight.map { bounds in
                min(bounds.upperBound, max(bounds.lowerBound, (asked?.number ?? bounds.lowerBound).rounded(.toNearestOrAwayFromZero)))
            }
            let plan = setup.plan
            let shown = RemoteScreenEvent(name: "screen_shown", props: [
                "screen": .string(plan.screen), "sha256": .string(plan.sha256), "placement": .string(plan.placement),
                "campaign": .string(plan.campaign),
                "price_tier": plan.priceTier.map(JSONValue.string) ?? .null, "ready_ms": .int(at - state.startedAtMs), "set_version": .int(plan.setVersion),
            ])
            return .ok(.init(state: .init(phase: .shown, startedAtMs: state.startedAtMs, shownAtMs: at, doneTaps: state.doneTaps), effects: [.show(height: height)], events: [shown]), result: .null)
        case "purchase":
            guard let package = args["packageId"]?.string else { return .refused(.badArgs) }
            guard setup.products.contains(where: { $0.sells(package) }) else { return .refused(.notInOffering) }
            return .ok(.init(state: state, effects: [.purchase(packageID: package)], waiting: .purchase(id: id, packageID: package)), result: .null)
        case "restore":
            return .ok(.init(state: state, effects: [.restore], waiting: .restore(id: id)), result: .null)
        case "close":
            let asked = present(args["how"])
            let how: RemoteScreenCloseHow? = asked == nil ? .action : asked?.string.flatMap(RemoteScreenCloseHow.init(rawValue:))
            guard let how, how == .closeButton || how == .action else { return .refused(.badArgs) }
            return .ok(closed(setup, state, at: at, how: how), result: .null)
        case "action":
            guard let name = args["name"]?.string else { return .refused(.badArgs) }
            guard let spec = setup.actions[name] else { return .refused(.unknownAction) }
            guard let given = (present(args["args"]) ?? .object([:])).object else { return .refused(.badArgs) }
            guard fits(given, spec) else { return .refused(.badArgs) }
            let event = RemoteScreenEvent(name: "screen_action", props: [
                "screen": .string(setup.plan.screen), "action": .string(name),
            ])
            return .ok(.init(state: state, effects: [.action(name: name, args: given)], events: [event]), result: .null)
        case "openURL":
            guard let text = args["url"]?.string else { return .refused(.badArgs) }
            guard isAllowed(text, hosts: setup.urlHosts) else { return .refused(.hostNotAllowed) }
            return .ok(.init(state: state, effects: [.openURL(text)]), result: .null)
        case "haptic":
            guard let kind = args["kind"]?.string.flatMap(RemoteScreenHaptic.init(rawValue:)) else { return .refused(.unknownHaptic) }
            return .ok(.init(state: state, effects: [.haptic(kind)]), result: .null)
        case "next":
            guard let name = args["name"]?.string, isStepResult(name) else { return .refused(.badArgs) }
            guard !RemoteScreenFlowStep.sdkResults.contains(name), setup.step?.next.contains(name) == true else { return .refused(.unknownStep) }
            return .ok(.init(state: state, effects: [.next(name)]), result: .null)
        case "openOffer":
            guard setup.step?.offerBanner == true else { return .refused(.unknownStep) }
            return .ok(.init(state: state, effects: [.openOffer]), result: .null)
        case "report":
            guard let surface = setup.surface else { return .refused(.unknownAction) }
            let turn = present(args["n"])
            guard turn == nil || count(turn).map({ surface.turns[$0] != nil }) == true else { return .refused(.badArgs) }
            let event = RemoteScreenEvent(name: "screen_action", props: [
                "screen": .string(setup.plan.screen), "action": .string("report_surface"),
            ])
            return .ok(.init(state: state, effects: [.report(turn: count(turn))], events: [event]), result: .null)
        case "turn":
            guard let surface = setup.surface else { return .refused(.unknownAction) }
            guard let n = count(args["n"]), surface.turns[n] == nil, let step = args["step"]?.string, isName(step),
                  let answers = args["answers"]?.object, answers.allSatisfy({ isName($0) && isAnswer($1) }) else { return .refused(.badArgs) }
            var next = setup
            next.surface?.turns[n] = ScreenSurface(state: .live)
            return .ok(.init(state: state, effects: [.turn(n: n, step: step, answers: answers)], setup: next), result: .null)
        case "apply":
            guard let name = args["name"]?.string, let tap = count(args["tap"]), let given = (present(args["args"]) ?? .object([:])).object,
                  let before = (present(args["before"]) ?? .object([:])).object else { return .refused(.badArgs) }
            guard let spec = setup.applies[name] else { return .refused(.unknownAction) }
            guard fits(given, spec), fits(given.merging(before) { _, was in was }, spec) else { return .refused(.badArgs) }
            if state.doneTaps.contains(tap) { return .ok(same, result: .string(RemoteScreenApplyResult.done.rawValue)) }
            let apply = RemoteScreenApply(name: name, args: given, before: before, tap: tap)
            return .ok(.init(state: state, effects: [.apply(apply)], applying: .init(id: id, apply: apply)), result: .null)
        case "track":
            guard let name = args["name"]?.string, isName(name),
                  let props = (present(args["props"]) ?? .object([:])).object, props.count <= trackMaxProps else { return .refused(.badTrack) }
            for (key, value) in props {
                guard isName(key), !trackReservedProps.contains(key), let text = value.string,
                      text.utf8.count <= trackMaxPropBytes else { return .refused(.badTrack) }
            }
            let event = RemoteScreenEvent(name: "screen_action", props: props.merging(
                ["screen": .string(setup.plan.screen), "action": .string(name)]
            ) { _, own in own })
            return .ok(.init(state: state, events: [event]), result: .null)
        default:
            return .refused(.unknownMethod)
        }
    }

    private static func fits(_ given: [String: JSONValue], _ spec: [String: RemoteScreenActionArg]) -> Bool {
        given.allSatisfy { spec[$0]?.fits($1) ?? false } && spec.allSatisfy { !$1.required || given[$0] != nil }
    }

    private static func count(_ value: JSONValue?) -> Int? {
        guard let value, value.number != nil, let count = value.int, count >= 1 else { return nil }
        return count
    }

    private static func isAnswer(_ value: JSONValue) -> Bool {
        value.string != nil || (value.number != nil && value.int != nil)
    }

    private static func isAllowed(_ text: String, hosts: Set<String>) -> Bool {
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              (parts.user ?? "").isEmpty, (parts.password ?? "").isEmpty, let host = parts.host?.lowercased() else { return false }
        return hosts.contains(host)
    }
}

public struct RemoteScreenHostMachine: Sendable {
    public private(set) var setup: RemoteScreenHostSetup
    public private(set) var state = RemoteScreenHostState()

    public init(setup: RemoteScreenHostSetup) {
        self.setup = setup
    }

    public mutating func step(_ input: RemoteScreenHostInput) -> RemoteScreenHostStep {
        apply(RemoteScreenHostRules.step(setup, state, input))
    }

    public mutating func settle(_ call: RemoteScreenStoreCall, _ answer: RemoteScreenStoreAnswer, at: Int) -> RemoteScreenHostStep {
        apply(RemoteScreenHostRules.settle(setup, state, call, answer, at: at))
    }

    public mutating func settle(_ call: RemoteScreenApplyCall, _ result: RemoteScreenApplyResult) -> RemoteScreenHostStep {
        apply(RemoteScreenHostRules.settle(setup, state, call, result))
    }

    public mutating func fail(_ reason: RemoteScreenFailure) -> RemoteScreenHostStep {
        apply(RemoteScreenHostRules.fail(setup, state, reason))
    }

    public mutating func reveal(atMs: Int) {
        guard state.phase == .shown else { return }
        state.shownAtMs = atMs
    }

    public mutating func retarget(_ plan: RemoteScreenPlan) {
        setup.plan = plan
    }

    public mutating func restep(_ step: RemoteScreenFlowStep?) {
        setup.step = step
    }

    public mutating func reoffer(_ offer: RemoteScreenOffer?, closable: Bool?) {
        setup.offer = offer
        setup.closable = closable
    }

    private mutating func apply(_ step: RemoteScreenHostStep) -> RemoteScreenHostStep {
        state = step.state
        if let next = step.setup { setup = next }
        return step
    }
}
