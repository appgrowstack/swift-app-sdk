import CampaignCore
import Foundation
import PurchasesCore
import Testing

enum PaywallCases {
    static func names(_ folder: String) -> [String] {
        let path = casesDirectory.appending(path: "paywall/\(folder)").path()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    static func load(_ folder: String, _ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: casesDirectory.appending(path: "paywall/\(folder)/\(name).json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func paywall(_ value: Any?) -> CampaignPaywall? {
        guard let object = value as? [String: Any] else { return nil }
        return CampaignPaywall(gate: (object["gate"] as? String).flatMap(PaywallGate.init(rawValue:)),
                               closeButton: (object["close_button"] as? String).flatMap(PaywallCloseButton.init(rawValue:)),
                               offering: (object["offering"] as? String).map { OfferingID(rawValue: $0) })
    }

    static func flow(_ value: Any?) -> ScreenFlow? {
        guard let object = value as? [String: Any], let start = object["start"] as? String, let raw = object["steps"] as? [String: Any] else {
            return nil
        }
        var steps: [String: ScreenFlowStep] = [:]
        for (id, item) in raw {
            guard let step = item as? [String: Any], let screen = step["screen"] as? String else { continue }
            steps[id] = ScreenFlowStep(screen: .id(screen), offering: (step["offering"] as? String).map { OfferingID(rawValue: $0) }, offer: step["offer"] as? String,
                                       next: step["next"] as? [String: String] ?? [:])
        }
        return ScreenFlow(start: start, steps: steps)
    }

    static func date(_ value: Any?) -> Date? {
        (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }

    static func millis(_ date: Date?) -> Int? {
        date.map { Int(($0.timeIntervalSince1970 * 1000).rounded()) }
    }

    static func window(_ value: Any?) -> OfferWindow? {
        (value as? [String: Any]).flatMap(OfferWindow.init(json:))
    }

    static func windowJSON(_ window: OfferWindow?) -> NSDictionary? {
        guard let window else { return nil }
        return [
            "offer_id": window.offerID, "started_at": millis(window.startedAt)!, "ends_at": millis(window.endsAt)!, "state": window.state.rawValue,
            "used_at": millis(window.usedAt).map { $0 as Any } ?? NSNull(),
        ]
    }

    static func packages(_ value: Any?) -> [PurchaseCatalogPackage] {
        ((value as? [Any]) ?? []).compactMap { item in
            guard let object = item as? [String: Any], let id = object["id"] as? String,
                  let plan = (object["plan"] as? String).flatMap(PurchasePlan.init(rawValue:)) else { return nil }
            let android = (object["android"] as? [String: Any]).flatMap { raw in
                (raw["product"] as? String).map { PurchaseAndroidProduct(product: $0, basePlan: raw["base_plan"] as? String) }
            }
            return PurchaseCatalogPackage(id: id, plan: plan, ios: object["ios"] as? String, android: android)
        }
    }
}

struct PaywallGateCaseTests {
    @Test func everyCaseIsRead() {
        #expect(PaywallCases.names("gate").count >= 18)
    }

    @Test(arguments: PaywallCases.names("gate"))
    func gate(_ name: String) throws {
        try expectGate(name, PaywallCases.load("gate", name))
    }

    @Test func everyMinimalPaywallCaseSharedWithKotlin() throws {
        let data = try Data(contentsOf: casesDirectory.deletingLastPathComponent().appending(path: "Parity/minimal-paywall.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        #expect(cases.count == 8)
        for json in cases { try expectGate(json["name"] as! String, json) }
    }

    private func expectGate(_ name: String, _ json: [String: Any]) throws {
        let placement = try #require(json["placement"] as? [String: Any])
        let result = (json["result"] as? [String: Any]).map { raw in
            var result = PaywallShownResult(PaywallShownResult.Kind(rawValue: raw["kind"] as! String)!,
                                            followUp: (raw["follow_up"] as? String).flatMap(PaywallShownResult.FollowUp.init(rawValue:)),
                                            minimal: (raw["minimal"] as? String).flatMap(PaywallShownResult.Minimal.init(rawValue:)))
            result.minimalClosed = raw["minimal"] as? String == "closed"
            return result
        }
        var input = PaywallGateInput(
            entitled: json["entitled"] as! Bool, fallbackGate: PaywallGate(rawValue: placement["fallback_gate"] as! String)!,
            forEntitled: placement["for_entitled"] as! Bool, campaign: PaywallCases.paywall(json["campaign"]),
            bundled: PaywallCases.paywall(json["bundled"]), followUp: json["follow_up"] as! Bool, result: result)
        input.minimalClosable = json["minimal_closable"] as? Bool ?? false
        let decision = PaywallRules.gate(input)
        let expect = try #require(json["expect"] as? [String: Any])
        #expect(decision.shown.rawValue == expect["shown"] as? String, "\(name): shown")
        #expect(decision.gate?.rawValue == expect["gate"] as? String, "\(name): gate")
        #expect(decision.closeButtonShown == expect["close_button_shown"] as? Bool, "\(name): close_button_shown")
        #expect(decision.backCloses == expect["back_closes"] as? Bool, "\(name): back_closes")
        #expect(decision.followUp.rawValue == expect["follow_up"] as? String, "\(name): follow_up")
        #expect(decision.backToOriginal == expect["back_to_original"] as? Bool, "\(name): back_to_original")
        #expect(decision.featureCalled == expect["feature_called"] as? Bool, "\(name): feature_called")
        #expect(decision.outcome?.rawValue == expect["outcome"] as? String, "\(name): outcome")
    }
}

struct PaywallFlowCaseTests {
    @Test func everyCaseIsRead() {
        #expect(PaywallCases.names("flow").count >= 20)
    }

    @Test(arguments: PaywallCases.names("flow"))
    func flow(_ name: String) throws {
        let json = try PaywallCases.load("flow", name)
        let flow = PaywallCases.flow(json["flow"])
        switch json["op"] as? String {
        case "step":
            let kinds = ((json["kinds"] as? [String: String]) ?? [:]).compactMapValues(RemoteScreenKind.init(rawValue:))
            let windows = ((json["windows"] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? String).flatMap(OfferWindowState.init(rawValue:)) }
            let result: ScreenFlowInput? = (json["result"] as? [String: String]).flatMap { raw in
                if let sdk = raw["sdk"] { return ScreenFlowResult(rawValue: sdk).map(ScreenFlowInput.sdk) }
                return raw["bridge"].map(ScreenFlowInput.bridge)
            }
            let answer = PaywallRules.flowStep(ScreenFlowStepRequest(flow: flow, kinds: kinds, windows: windows, stack: json["stack"] as? [String] ?? [],
                                                                    result: result))
            let expect = try #require(json["expect"] as? [String: Any])
            #expect((answer.refused ? "unknown_step" : nil) == expect["error"] as? String, "\(name): error")
            #expect(answer.to == expect["to"] as? String, "\(name): to")
            #expect(answer.skipped == expect["skipped"] as? [String], "\(name): skipped")
            #expect(answer.presentation?.rawValue == expect["presentation"] as? String, "\(name): presentation")
            #expect(answer.stack == expect["stack"] as? [String], "\(name): stack")
            #expect(answer.campaignResult?.rawValue == expect["campaign_result"] as? String, "\(name): campaign_result")
        case "check":
            let offers = ((json["offers"] as? [[String: Any]]) ?? []).map { raw in
                CampaignTimedOffer(id: raw["id"] as! String, offering: (raw["offering"] as? String).map { OfferingID(rawValue: $0) },
                                  windowMinutes: raw["window_minutes"] as? Int)
            }
            let problems = try #require(flow).check(offers: offers, otherOfferSteps: json["other_offer_steps"] as? [String] ?? [])
            let got = problems.map { "\($0.check.rawValue) \($0.step ?? "-")" }.sorted()
            let want = ((json["expect"] as? [[String: Any]]) ?? []).map { "\($0["check"] as! String) \(($0["step"] as? String) ?? "-")" }.sorted()
            #expect(got == want, "\(name)")
        default:
            Issue.record("\(name): 知らない op")
        }
    }
}

struct OfferWindowCaseTests {
    @Test func everyCaseIsRead() {
        #expect(PaywallCases.names("offer-window").count >= 17)
    }

    @Test(arguments: PaywallCases.names("offer-window"))
    func offerWindow(_ name: String) throws {
        let json = try PaywallCases.load("offer-window", name)
        switch json["op"] as? String {
        case "state":
            let state = OfferWindowRules.state(PaywallCases.window(json["window"]), now: try #require(PaywallCases.date(json["now"])))
            #expect(state?.rawValue == json["expect"] as? String, "\(name)")
        case "start":
            let window = OfferWindowRules.start(existing: PaywallCases.window(json["existing"]), offerID: json["offer_id"] as! String,
                                                startedAt: try #require(PaywallCases.date(json["started_at"])),
                                                serverNow: try #require(PaywallCases.date(json["server_now"])), windowMinutes: json["window_minutes"] as! Int)
            #expect(PaywallCases.windowJSON(window) == json["expect"] as? NSDictionary, "\(name)")
        case "merge":
            let window = OfferWindowRules.merge(local: PaywallCases.window(json["local"]), server: PaywallCases.window(json["server"]),
                                                now: try #require(PaywallCases.date(json["now"])))
            #expect(PaywallCases.windowJSON(window) == json["expect"] as? NSDictionary, "\(name)")
        case "use":
            let raw = try #require(json["purchase"] as? [String: Any])
            let purchase = OfferWindowPurchase(store: StoreName(rawValue: raw["store"] as! String)!, productID: raw["product_id"] as! String,
                                               basePlan: raw["base_plan"] as? String)
            let window = OfferWindowRules.use(PaywallCases.window(json["window"]), packages: PaywallCases.packages(json["packages"]), purchase: purchase,
                                              now: try #require(PaywallCases.date(json["now"])))
            #expect(PaywallCases.windowJSON(window) == json["expect"] as? NSDictionary, "\(name)")
        default:
            Issue.record("\(name): 知らない op")
        }
    }
}
