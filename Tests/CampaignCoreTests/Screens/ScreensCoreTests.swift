import CampaignCore
import CampaignTesting
import Foundation
import PurchasesCore
import RulesCore
import SurfaceCore
import Testing

private let bundleA = Data("<html>a</html>".utf8)
private let bundleB = Data("<html>b</html>".utf8)
private let shaA = RemoteScreenBundles.sha256(bundleA)
private let shaB = RemoteScreenBundles.sha256(bundleB)

private func spec(_ id: String, sha: String, kind: RemoteScreenKind = .paywall) -> RemoteScreenSpec {
    RemoteScreenSpec(id: id, sha256: sha, kind: kind, minHost: ["ios": "0.1.0"])
}

enum Cases {
    static func url(_ folder: String) -> URL {
        casesDirectory.appending(path: folder)
    }

    static func names(_ folder: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: url(folder).path())) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    static func load(_ folder: String, _ name: String) throws -> [String: JSONValue] {
        let data = try Data(contentsOf: url(folder).appending(path: "\(name).json"))
        return try #require(JSONValue.parse(data)?.object)
    }
}

private func fact(_ json: JSONValue) -> RemoteScreenFact? {
    switch json {
    case .string(let value): .string(value)
    case .int(let value): .int(value)
    case .double(let value): .double(value)
    case .bool(let value): .bool(value)
    default: nil
    }
}

private func argsByName(_ declared: JSONValue?) throws -> [String: [String: RemoteScreenActionArg]] {
    try (declared?.object ?? [:]).mapValues { action in
        try (action.object?["args"]?.object ?? [:]).mapValues { value in
            let kind = try #require(value.object?["type"]?.string.flatMap(RemoteScreenActionArg.Kind.init(rawValue:)))
            return RemoteScreenActionArg(kind, required: value.object?["required"]?.bool ?? false)
        }
    }
}

private func setup(_ json: [String: JSONValue]) throws -> RemoteScreenHostSetup {
    let plan = try #require(json["plan"]?.object)
    let bounds = plan["inline_height"]?.object
    let height = bounds.flatMap { b in b["min"]?.number.flatMap { lo in b["max"]?.number.map { lo...$0 } } }
    let manifest = try #require(json["manifest"]?.object)
    var facts: [String: RemoteScreenFact] = [:]
    for (name, value) in json["facts"]?.object ?? [:] { facts[name] = fact(value) }
    return RemoteScreenHostSetup(
        plan: RemoteScreenPlan(
            screen: try #require(plan["screen"]?.string), sha256: try #require(plan["sha256"]?.string),
            kind: try #require(plan["kind"]?.string.flatMap(RemoteScreenKind.init(rawValue:))),
            placement: try #require(plan["placement"]?.string), campaign: try #require(plan["campaign"]?.string),
            priceTier: plan["price_tier"]?.string,
            setVersion: try #require(plan["set_version"]?.int), inlineHeight: height),
        lang: try #require(json["lang"]?.string), region: try #require(json["region"]?.string),
        actions: try argsByName(manifest["actions"]), urlHosts: Set(manifest["url_hosts"]?.array?.compactMap(\.string) ?? []),
        products: json["products"]?.array?.compactMap(RemoteScreenProduct.init(json:)) ?? [],
        screenFacts: json["screen_facts"]?.array?.compactMap(\.string) ?? [], facts: facts,
        step: json["step"]?.object.map { step in
            RemoteScreenFlowStep(next: Set(step["next"]?.array?.compactMap(\.string) ?? []), offerBanner: step["offer_banner"]?.bool ?? false)
        }, offer: RemoteScreenOffer(json: json["offer"]), closable: json["closable"]?.bool,
        surface: json["surface"].flatMap(ScreenSurface.init(json:)), applies: try argsByName(manifest["applies"]))
}

private func input(_ json: [String: JSONValue]) throws -> RemoteScreenHostInput {
    let at = try #require(json["at_ms"]?.int)
    switch json["kind"]?.string {
    case "message": return .message(atMs: at, try #require(json["message"]?.string))
    case "tick": return .tick(atMs: at)
    case "reset": return .reset(atMs: at)
    case "surface": return .surface(atMs: at, try #require(ScreenSurface(json: .object(json))), turn: json["turn"]?.int)
    case "update":
        var facts: [String: RemoteScreenFact] = [:]
        for (name, value) in json["facts"]?.object ?? [:] { facts[name] = fact(value) }
        return .update(atMs: at, facts: facts, products: json["products"]?.array?.compactMap(RemoteScreenProduct.init(json:)) ?? [])
    default: return .nativeClose(atMs: at, how: try #require(json["how"]?.string.flatMap(RemoteScreenCloseHow.init(rawValue:))))
    }
}

private func eventJSON(_ event: RemoteScreenEvent) -> JSONValue {
    .object(["name": .string(event.name), "props": .object(event.props)])
}

struct BridgeCaseTests {
    @Test(arguments: Cases.names("screens/bridge"))
    func bridge(_ name: String) throws {
        let json = try Cases.load("screens/bridge", name)
        let setup = try setup(try #require(json["setup"]?.object))
        let store = try #require(json["setup"]?.object?["store"]?.object)
        var machine = RemoteScreenHostMachine(setup: setup)
        if let context = json["context"] {
            #expect(setup.context.sameValue(as: context), "\(name): context \(setup.context.text)")
        }
        for (index, step) in (json["steps"]?.array ?? []).enumerated() {
            let given = try #require(step.object?["input"]?.object)
            let expect = try #require(step.object?["expect"]?.object)
            var out = machine.step(try input(given))
            if let call = out.waiting {
                let answer: RemoteScreenStoreAnswer = switch call {
                case .purchase: .purchase(try #require(store["purchase"]?.string.flatMap(RemoteScreenPurchaseResult.init(rawValue:))))
                case .restore: .restore(try #require(store["restore"]?.string.flatMap(RemoteScreenRestoreResult.init(rawValue:))))
                }
                let settled = machine.settle(call, answer, at: try #require(given["at_ms"]?.int))
                out.reply = settled.reply
                out.effects += settled.effects
                out.events += settled.events
            }
            if let call = out.applying {
                let applied = try #require(json["setup"]?.object?["applied"]?.string.flatMap(RemoteScreenApplyResult.init(rawValue:)))
                let settled = machine.settle(call, applied)
                out.reply = settled.reply
                out.events += settled.events
            }
            let reply = try out.reply.map { try #require(JSONValue.parse($0)) } ?? .null
            let where_ = "\(name) step \(index + 1)"
            #expect(reply.sameValue(as: expect["reply"] ?? .null), "\(where_): reply \(reply.text)")
            #expect((out.push?.json ?? .null).sameValue(as: expect["push"] ?? .null), "\(where_): push")
            #expect(JSONValue.array(out.effects.map(\.json)).sameValue(as: expect["effects"] ?? .null), "\(where_): effects")
            #expect(JSONValue.array(out.events.map(eventJSON)).sameValue(as: expect["events"] ?? .null), "\(where_): events")
            #expect(machine.state.phase.rawValue == expect["phase"]?.string, "\(where_): phase")
        }
    }

    @Test func everyRefusalHasAName() {
        #expect(RemoteScreenBridgeError.allCases.count == 10)
    }

    @Test func aBridgeErrorBeforeReadyFallsBack() {
        let plan = RemoteScreenPlan(screen: "a", sha256: shaA, kind: .paywall, placement: "p", campaign: "c")
        var machine = RemoteScreenHostMachine(setup: RemoteScreenHostSetup(plan: plan, lang: "ja", region: "JP"))
        #expect(machine.fail(.bridgeError).effects == [.fallback(.bridgeError)])
        #expect(machine.state.phase == .failed)
    }
}

struct FixtureSetupCaseTests {
    @Test(arguments: Cases.names("preview/host"))
    func host(_ name: String) throws {
        let json = try Cases.load("preview/host", name)
        let fixtureName = try #require(json["fixture"]?.string)
        let fixture = try #require(RemoteScreenFixture(json: .object(try Cases.load("screens/fixtures", fixtureName))))
        let kind = try #require(json["kind"]?.string.flatMap(RemoteScreenKind.init(rawValue:)))
        let got = RemoteScreenFixtureSetup.setup(screen: try #require(json["screen"]?.string), sha256: try #require(json["sha256"]?.string),
                                                 kind: kind, fixture: fixture, lang: try #require(json["lang"]?.string),
                                                 now: Date(timeIntervalSince1970: Double(json["now"]?.int ?? 0) / 1000))
        let expectJSON = try #require(json["expect"]?.object)
        let want = try setup(expectJSON)
        #expect(got.plan == want.plan, "\(name): plan")
        #expect(got.lang == want.lang && got.region == want.region, "\(name): lang と region")
        #expect(got.products == want.products, "\(name): products")
        #expect(Set(got.screenFacts) == Set(want.screenFacts) && got.screenFacts.count == want.screenFacts.count, "\(name): screen_facts")
        #expect(got.facts == want.facts, "\(name): facts")
        #expect(got.offer == want.offer && got.closable == want.closable, "\(name): offer と closable")
        #expect(got.actions.isEmpty && got.urlHosts.isEmpty, "\(name): manifest")
        let store = try #require(expectJSON["store"]?.object)
        #expect(store["purchase"]?.string == "cancelled" && store["restore"]?.string == "nothing", "\(name): store")
    }

    @MainActor @Test func purchasingAlwaysCancelsAndRestoresNothing() async throws {
        let fixture = try #require(RemoteScreenFixture(json: .object(try Cases.load("screens/fixtures", "gohobi"))))
        let purchasing = RemoteScreenFixturePurchasing(fixture: fixture)
        let offering = try await purchasing.offering("default")
        #expect(offering.packages.map(\.id) == fixture.products.map(\.packageID))
        #expect(offering.packages.map(\.productID) == fixture.products.map(\.productID))
        #expect(await purchasing.purchase(offering.packages[0], option: nil) == .cancelled)
        #expect(await purchasing.restore() == .nothingToRestore)
    }
}

struct SelectCaseTests {
    @Test(arguments: Cases.names("screens/select"))
    func select(_ name: String) throws {
        let json = try Cases.load("screens/select", name)
        let screens = RemoteScreenSpec.screens(json["screens"])
        var stored: [String: String] = [:]
        for (sha, value) in json["stored"]?.object ?? [:] { stored[sha] = value.string }
        let outcome = RemoteScreenSelection.choose(
            show: try #require(json["show"]?.string), screens: screens, platform: try #require(json["platform"]?.string),
            hostVersion: try #require(json["host_version"]?.string)) { sha in
                guard let kept = stored[sha] else { return .missing }
                return kept == sha ? .matches : .mismatch
            }
        let expect = try #require(json["expect"]?.object)
        #expect((outcome.shown ?? "skip") == expect["shown"]?.string, "\(name)")
        #expect((outcome.sha256.map(JSONValue.string) ?? .null) == expect["sha256"], "\(name)")
        let failed = expect["failed"]?.array?.compactMap { item -> RemoteScreenSelection.Failed? in
            guard let screen = item.object?["screen"]?.string,
                  let reason = item.object?["reason"]?.string.flatMap(RemoteScreenFailure.init(rawValue:)) else { return nil }
            return .init(screen: screen, reason: reason)
        }
        #expect(outcome.failed == failed, "\(name)")
    }

    @Test func screensCarryTheScriptHashAndSize() throws {
        let json = try Cases.load("screens/select", "show")
        let p1 = try #require(RemoteScreenSpec.screens(json["screens"])["p1"])
        #expect(p1.scriptSHA256 == "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
        #expect(p1.bytes == 1000)
    }

    @Test func aPaywallOrFullscreenWithPresentationSheetOpensAsASheet() throws {
        let sha = String(repeating: "a", count: 64)
        func spec(_ kind: String, _ presentation: String?) throws -> RemoteScreenSpec {
            let tail = presentation.map { #","presentation":"\#($0)""# } ?? ""
            return try #require(RemoteScreenSpec(id: "p1", json: JSONValue.parse(#"{"sha256":"\#(sha)","script_sha256":"\#(scriptHash)","kind":"\#(kind)"\#(tail)}"#) ?? .null))
        }
        #expect(try spec("paywall", nil).presentation == .full)
        #expect(try spec("paywall", "drawer").presentation == .full)
        #expect(try spec("paywall", "sheet").presentation == .sheet)
        #expect(try !spec("paywall", nil).presentsAsSheet)
        #expect(try spec("paywall", "sheet").presentsAsSheet)
        #expect(try spec("fullscreen", "sheet").presentsAsSheet)
        #expect(try spec("sheet", nil).presentsAsSheet)
        #expect(try !spec("modal", "sheet").presentsAsSheet)
    }
}

struct BundleTests {
    @Test func prefetchKeepsOnlyBundlesWhoseHashMatches() async {
        let store = MemoryRemoteScreenBundleStore()
        let fetcher = FakeRemoteScreenBundleFetcher([shaA: bundleB, shaB: bundleB])
        let bundles = RemoteScreenBundles(fetcher: fetcher, store: store)
        let ready = await bundles.prefetch([spec("a", sha: shaA), spec("b", sha: shaB)])
        #expect(ready == [shaB])
        #expect(store.stored.keys.sorted() == [shaB])
        #expect(await bundles.stored(sha256: shaA) == .missing)
        #expect(await bundles.stored(sha256: shaB) == .ready(bundleB))
    }

    @Test func aKeptBundleIsNotFetchedAgainAndOldOnesArePruned() async {
        let store = MemoryRemoteScreenBundleStore([shaA: bundleA, shaB: bundleB])
        let fetcher = FakeRemoteScreenBundleFetcher([:])
        let bundles = RemoteScreenBundles(fetcher: fetcher, store: store)
        await bundles.prefetch([spec("a", sha: shaA)])
        #expect(fetcher.fetches.isEmpty)
        #expect(store.stored.keys.sorted() == [shaA])
    }

    @Test func aMissingBundleIsFetchedOnDemandWithoutPruningTheOthers() async {
        let store = MemoryRemoteScreenBundleStore([shaA: bundleA])
        let fetcher = FakeRemoteScreenBundleFetcher([shaB: bundleB])
        let bundles = RemoteScreenBundles(fetcher: fetcher, store: store)
        #expect(await bundles.storedOrFetched(sha256: shaB) == .ready(bundleB))
        #expect(store.stored.keys.sorted() == [shaA, shaB].sorted())
        #expect(await bundles.storedOrFetched(sha256: shaA) == .ready(bundleA))
        #expect(fetcher.fetches == [shaB])
    }

    @Test func aBundleFetchedOnDemandWithTheWrongHashIsNotKept() async {
        let store = MemoryRemoteScreenBundleStore()
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([shaA: bundleB]), store: store)
        #expect(await bundles.storedOrFetched(sha256: shaA) == .mismatch)
        #expect(await RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: store).storedOrFetched(sha256: shaA) == .missing)
        #expect(store.stored.isEmpty)
    }

    @Test func aBundleChangedOnDiskIsAMismatch() async {
        let store = MemoryRemoteScreenBundleStore([shaA: bundleB])
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: store)
        let stored = await bundles.stored(sha256: shaA)
        #expect(stored == .mismatch)
        #expect(RemoteScreenSelection.failure(spec("a", sha: shaA), stored: stored.hash) == .hashMismatch)
    }

    @Test func tooLargeIsNotKept() async {
        let big = Data(count: RemoteScreenBundles.maxBytes + 1)
        let sha = RemoteScreenBundles.sha256(big)
        let store = MemoryRemoteScreenBundleStore()
        await RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([sha: big]), store: store).prefetch([spec("a", sha: sha)])
        #expect(store.stored.isEmpty)
    }
}

struct PricingTests {
    private let ladder = [
        RemoteScreenPriceTier(id: "t4800", offering: "tier_4800"),
        RemoteScreenPriceTier(id: "t6000", offering: "no_trial", isDefault: true),
        RemoteScreenPriceTier(id: "t7800", offering: "tier_7800"),
    ]

    @Test func thePersonsTier() {
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t7800", assignmentSource: "app_transaction", storefront: "JPN")?.offering == "tier_7800")
    }

    @Test func theDefaultWithoutATier_onAnInstallID_inEuropeAndForAnUnknownTier() {
        #expect(RemoteScreenPricing.tier(ladder, personTier: nil, assignmentSource: "app_transaction", storefront: "JPN")?.id == "t6000")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "install_id", storefront: "JPN")?.id == "t6000")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "app_transaction", storefront: "DEU")?.id == "t6000")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t4800", assignmentSource: "app_transaction", storefront: "gb")?.id == "t6000")
        #expect(RemoteScreenPricing.tier(ladder, personTier: "t9999", assignmentSource: "app_transaction", storefront: "JPN")?.id == "t6000")
        #expect(RemoteScreenPricing.tier([], personTier: "t4800", assignmentSource: nil, storefront: nil) == nil)
    }
}

private struct Recorded: Equatable {
    let name: String
    let props: [String: JSONValue]
}

struct PaywallRecordTests {
    private let annual = RemoteScreenProduct(packageID: "$rc_annual", productID: "pro.annual", price: "¥6,000", period: .year)

    @Test func thePaywallRecordsMatchTheParityFixtureSharedWithKotlin() throws {
        let data = try Data(contentsOf: casesDirectory.deletingLastPathComponent().appending(path: "Parity/paywall-events.json"))
        let fixture = try #require(JSONValue.parse(data)?.object)
        let planJSON = try #require(fixture["plan"]?.object)
        let steps = try #require(fixture["steps"]?.object)
        let screen = try #require(planJSON["screen"]?.string)
        let placement = try #require(planJSON["placement"]?.string)
        let plan = RemoteScreenPlan(screen: screen, sha256: shaA, kind: .paywall, placement: placement,
                                    source: planJSON["source"]?.string, campaign: "c")
        let nth = try #require(planJSON["nth"]?.int)
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ key: String) throws -> Date {
            let seconds = try #require(steps[key]?.int)
            return start.addingTimeInterval(Double(seconds))
        }
        let resultName = try #require(steps["result"]?.string)
        let result = try #require(RemoteScreenPurchaseResult(rawValue: resultName))
        var recorder = RemoteScreenPaywallRecorder(plan: plan, paywallID: "0000abcd")
        let events = recorder.shown(at: try at("shown_s"), nth: { nth })
            + recorder.purchaseTapped(annual, at: try at("tapped_s"))
            + recorder.purchaseResult(annual, result, at: try at("result_s"))
            + recorder.closed(.purchased, at: try at("result_s"))
        let expected = try #require(fixture["events"]?.array).map { event in
            let props = event.object?["props"]?.object?.map { entry in
                (entry.key, entry.value == .string("<pw_id>") ? JSONValue.string("0000abcd") : entry.value)
            } ?? []
            return Recorded(name: event.object?["name"]?.string ?? "", props: Dictionary(uniqueKeysWithValues: props))
        }
        #expect(events.map { Recorded(name: $0.name, props: $0.props) }
            == expected)
    }

    @Test func aPaywallLeftForTheBackgroundIsRecordedWithHowLongItWasOpen() {
        let plan = RemoteScreenPlan(screen: "a", sha256: shaA, kind: .paywall, placement: "trial_home", source: "trial_home", campaign: "c")
        var recorder = RemoteScreenPaywallRecorder(plan: plan, paywallID: "0000abcd")
        let start = Date(timeIntervalSince1970: 1_000)
        #expect(recorder.backgrounded(at: start).isEmpty)
        _ = recorder.shown(at: start, nth: { 1 })
        let events = recorder.backgrounded(at: start.addingTimeInterval(13))
        #expect(events.map(\.name) == ["paywall_backgrounded"])
        #expect(events[0].props["open_s"] == .int(13))
        #expect(events[0].props["pw_id"] == .string("0000abcd"))
        #expect(events[0].props["placement"] == .string("trial_home"))
        let card = RemoteScreenPlan(screen: "card", sha256: shaA, kind: .card, placement: "home_top", campaign: "c")
        var cardRecorder = RemoteScreenPaywallRecorder(plan: card)
        _ = cardRecorder.shown(at: start, nth: { 1 })
        #expect(cardRecorder.backgrounded(at: start).isEmpty)
    }

    @Test func withoutASourceThePlacementIsTheSource() {
        let plan = RemoteScreenPlan(screen: "a", sha256: shaA, kind: .paywall, placement: "locked_feature", campaign: "c")
        var recorder = RemoteScreenPaywallRecorder(plan: plan)
        #expect(recorder.shown(at: Date(), nth: { 1 })[0].props["source"] == .string("locked_feature"))
    }

    @Test func theSourceOfTheRequestReachesThePlan() {
        let request = RemoteScreenRequest(screen: spec("a", sha: shaA), placement: "locked_feature", source: "limit")
        #expect(RemoteScreenPlan(request).source == "limit")
        #expect(RemoteScreenPlan(request).placement == "locked_feature")
    }

    @Test func otherKindsSendNoPaywallRecords() {
        let plan = RemoteScreenPlan(screen: "card", sha256: shaA, kind: .card, placement: "home_top", campaign: "c")
        var recorder = RemoteScreenPaywallRecorder(plan: plan)
        #expect(recorder.shown(at: Date(), nth: { Issue.record("counted a card"); return 0 }).isEmpty)
        #expect(recorder.closed(.closeButton, at: Date()).isEmpty)
    }

    @Test func fullScreensAlwaysHaveTheCloseButton() {
        #expect(RemoteScreenKind.allCases.filter(\.requiresCloseButton) == [.paywall, .fullscreen])
        #expect(RemoteScreenKind.allCases.filter(\.isInline) == [.card, .banner])
    }
}

struct IntroOfferTests {
    private let firstYear = RemoteScreenIntroOffer(price: "¥5,000", period: .year, paymentMode: .payUpFront, renewalPrice: "¥6,000")

    @Test func theProductCarriesTheFirstYearPriceAndThePriceFromYearTwo() throws {
        let product = RemoteScreenProduct(
            packageID: "$rc_annual", productID: "gohobi.pro.annual.notrial", price: "¥6,000", pricePerMonth: "¥500", period: .year,
            hasIntroOffer: true, introOffer: firstYear)
        let offer = try #require(product.json.object?["intro_offer"]?.object)
        #expect(offer["price"]?.string == "¥5,000")
        #expect(offer["period"]?.string == "year")
        #expect(offer["period_count"]?.int == 1)
        #expect(offer["cycles"]?.int == 1)
        #expect(offer["payment_mode"]?.string == "pay_up_front")
        #expect(offer["renewal_price"]?.string == "¥6,000")
        #expect(RemoteScreenProduct(json: product.json) == product)
    }

    @Test func aProductWithoutAnOfferHasNoIntroOfferKey() {
        let product = RemoteScreenProduct(packageID: "$rc_monthly", productID: "gohobi.pro.monthly", price: "¥1,500", period: .month)
        #expect(product.json.object?["intro_offer"] == nil)
        #expect(RemoteScreenProduct(json: product.json)?.introOffer == nil)
    }

    @Test func aBrokenOfferIsDropped() throws {
        let json = try #require(JSONValue.parse(#"{"package_id":"a","product_id":"b","price":"¥6,000","period":"year","has_intro_offer":true,"intro_offer":{"price":"¥5,000","period":"decade"}}"#))
        let product = try #require(RemoteScreenProduct(json: json))
        #expect(product.introOffer == nil)
    }
}

struct CloseSideTests {
    @Test func startIsTheLeftInLeftToRightAndTheRightInRightToLeft() {
        #expect(RemoteScreenClose.corner(.start, lang: "ja") == .topLeft)
        #expect(RemoteScreenClose.corner(.end, lang: "en-US") == .topRight)
        #expect(RemoteScreenClose.corner(.start, lang: "ar") == .topRight)
        #expect(RemoteScreenClose.corner(.end, lang: "he_IL") == .topLeft)
    }

    @Test func withoutACloseSideTheButtonStaysTopRight() {
        #expect(RemoteScreenClose.corner(nil, lang: "ja") == .topRight)
        #expect(RemoteScreenClose.corner(nil, lang: "ar") == .topRight)
    }

    @Test func theScreenReadsItsCloseSideAndIgnoresAnUnknownOne() throws {
        let sha = String(repeating: "a", count: 64)
        func close(_ text: String?) throws -> RemoteScreenClose? {
            let tail = text.map { #","close":"\#($0)""# } ?? ""
            return try #require(RemoteScreenSpec(id: "p1", json: JSONValue.parse(#"{"sha256":"\#(sha)","script_sha256":"\#(scriptHash)","kind":"paywall"\#(tail)}"#) ?? .null)).close
        }
        #expect(try close("start") == .start)
        #expect(try close("end") == .end)
        #expect(try close("middle") == nil)
        #expect(try close(nil) == nil)
    }
}

struct PassAndPerDayTests {
    @Test func aPassCarriesItsLengthAndThePricePerDay() throws {
        let pass = RemoteScreenProduct(packageID: "pass_3m", productID: "pro.pass.3m", price: "¥2,700", pricePerDay: "¥30", period: .pass,
                                       passLength: RemoteScreenPassLength(unit: .month, count: 3))
        let json = try #require(pass.json.object)
        #expect(json["period"]?.string == "pass")
        #expect(json["price_per_day"]?.string == "¥30")
        #expect(json["pass_length"]?.object?["unit"]?.string == "month")
        #expect(json["pass_length"]?.object?["count"]?.int == 3)
        #expect(RemoteScreenProduct(json: pass.json) == pass)
        #expect(pass.plan == "pass")
        #expect(pass.period.days(pass: pass.passLength) == 90)
    }

    @Test func aSubscriptionHasNoPassLength() throws {
        let yearly = RemoteScreenProduct(packageID: "$rc_annual", productID: "a", price: "¥6,000", period: .year,
                                         passLength: RemoteScreenPassLength(unit: .month, count: 3))
        #expect(yearly.json.object?["pass_length"] == nil)
        #expect(yearly.json.object?["price_per_day"] == nil)
        #expect(yearly.period.days(pass: nil) == 365)
        #expect(RemoteScreenProduct.Period.lifetime.days(pass: nil) == nil)
        let broken = try #require(JSONValue.parse(#"{"package_id":"a","product_id":"b","price":"¥2,700","period":"pass","pass_length":{"unit":"decade","count":1}}"#))
        #expect(try #require(RemoteScreenProduct(json: broken)).passLength == nil)
    }
}

struct PriceAmountTests {
    @Test func theProductCarriesThePriceAmountAndCurrencyForThePage() throws {
        let monthly = RemoteScreenProduct(packageID: "$rc_monthly", productID: "pro.monthly", price: "¥1,500", period: .month)
            .with(priceAmountMicros: RemoteScreenProduct.micros(Decimal(1500)), currencyCode: "JPY")
        let json = try #require(monthly.json.object)
        #expect(json["price_amount_micros"]?.int == 1_500_000_000)
        #expect(json["currency_code"]?.string == "JPY")
        #expect(RemoteScreenProduct(json: monthly.json) == monthly)
        #expect(monthly.with(commitment: nil).priceAmountMicros == 1_500_000_000)
    }

    @Test func centsBecomeExactMicros() {
        #expect(RemoteScreenProduct.micros(Decimal(string: "9.99")!) == 9_990_000)
        #expect(RemoteScreenProduct.micros(Decimal(string: "0.0000005")!) == 1)
    }

    @Test func anOldHostOrABrokenCurrencySendsNoAmount() throws {
        let old = RemoteScreenProduct(packageID: "$rc_annual", productID: "a", price: "¥6,000", period: .year)
        #expect(old.json.object?["price_amount_micros"] == nil)
        #expect(old.json.object?["currency_code"] == nil)
        let lower = old.with(priceAmountMicros: 6_000_000_000, currencyCode: "jpy")
        #expect(lower.priceAmountMicros == nil)
        #expect(lower.json.object?["currency_code"] == nil)
        let alone = old.with(priceAmountMicros: 6_000_000_000, currencyCode: nil)
        #expect(alone.json.object?["price_amount_micros"] == nil)
        let negative = old.with(priceAmountMicros: -1, currencyCode: "JPY")
        #expect(negative.currencyCode == nil)
    }
}

struct CommitmentTests {
    private let monthly = RemoteScreenCommitment(packageID: "12mo_commitment", price: "¥500", installments: 12, totalPrice: "¥6,000")

    @Test func theYearlyProductCarriesTheMonthlyCommitmentPlan() throws {
        let product = RemoteScreenProduct(
            packageID: "$rc_annual", productID: "gohobi.pro.annual.notrial", price: "¥6,000", pricePerMonth: "¥500", period: .year
        ).with(commitment: monthly)
        let commitment = try #require(product.json.object?["commitment"]?.object)
        #expect(commitment["package_id"]?.string == "12mo_commitment")
        #expect(commitment["price"]?.string == "¥500")
        #expect(commitment["period"]?.string == "month")
        #expect(commitment["installments"]?.int == 12)
        #expect(commitment["total_price"]?.string == "¥6,000")
        #expect(RemoteScreenProduct(json: product.json) == product)
    }

    @Test func aConsumableIsNotAProductOfAPaywall() {
        let seat = PurchasePackage(id: "seat", offering: "default", productID: "seat", plan: .consumable, price: "¥3,000")
        #expect(RemoteScreenProduct(package: seat) == nil)
    }

    @Test func theStorePlanIsShownWithItsOwnPackageAndPrice() throws {
        let plan = PurchaseCommitment(packageID: "12mo_commitment", price: "¥500", priceAmountMicros: 500_000_000, installments: 12, totalPrice: "¥6,000")
        let annual = PurchasePackage(id: "$rc_annual", offering: "default", productID: "annual", plan: .annual, price: "¥5,000",
                                     priceAmountMicros: 5_000_000_000, currencyCode: "JPY", commitment: plan)
        let product = try #require(RemoteScreenProduct(package: annual, locale: Locale(identifier: "ja_JP")))
        #expect(product.commitment == monthly)
        #expect(product.sells("$rc_annual") && product.sells("12mo_commitment") && !product.sells("$rc_monthly"))
        let committed = annual.committed.flatMap { RemoteScreenProduct(package: $0, locale: Locale(identifier: "ja_JP")) }
        #expect(committed?.price == "¥500" && committed?.pricePerMonth?.contains("500") == true)
    }

    @Test func withoutThePlanThereIsNoCommitmentKey() throws {
        let product = RemoteScreenProduct(packageID: "$rc_annual", productID: "a", price: "¥6,000", period: .year)
        #expect(product.json.object?["commitment"] == nil)
        let broken = try #require(JSONValue.parse(#"{"package_id":"a","product_id":"b","price":"¥6,000","period":"year","commitment":{"price":"¥500"}}"#))
        #expect(try #require(RemoteScreenProduct(json: broken)).commitment == nil)
    }
}
