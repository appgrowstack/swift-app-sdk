import Foundation
import PurchasesCore
import Testing

let casesDirectory = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases")

enum EntitlementCases {
    static var names: [String] { names(in: "entitlement") }

    static func names(in table: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder(table).path())) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    private static func folder(_ table: String) -> URL { casesDirectory.appending(path: "paywall/\(table)") }

    static func load(_ name: String, in table: String = "entitlement") throws -> [String: Any] {
        let data = try Data(contentsOf: folder(table).appending(path: "\(name).json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

func date(_ value: Any?) -> Date? {
    guard let number = value as? NSNumber else { return nil }
    return Date(timeIntervalSince1970: number.doubleValue / 1000)
}

func millis(_ value: Date?) -> Int? {
    value.map { Int(($0.timeIntervalSince1970 * 1000).rounded()) }
}

func grantJSON(_ grant: EntitlementGrant?) -> NSDictionary? {
    guard let grant else { return nil }
    return [
        "kind": grant.kind.rawValue, "reason": grant.reason, "until": millis(grant.until).map { $0 as Any } ?? NSNull(),
        "by": grant.by.map { $0 as Any } ?? NSNull(),
    ]
}

struct EntitlementCaseTests {
    @Test func everyCaseIsRead() {
        #expect(EntitlementCases.names.count == 45)
        #expect(EntitlementCases.names(in: "pass-stack").count == 11)
        #expect(EntitlementCases.names(in: "purchase-end").count == 10)
    }

    @Test(arguments: EntitlementCases.names)
    func resolve(_ name: String) throws {
        let json = try EntitlementCases.load(name)
        let now = try #require(date(json["now"]))
        let override = (json["override"] as? [String: Any]).map { raw in
            EntitlementOverride(kind: EntitlementOverride.Kind(rawValue: raw["kind"] as! String)!, productID: raw["product_id"] as? String)
        }
        var cache: EntitlementCache?
        if let raw = json["cache"] as? [String: Any] {
            let body = try #require(raw["entitlement"] as? [String: Any])
            let entitlement = try #require(ServerEntitlement(json: body))
            cache = EntitlementCache(entitlement: entitlement, readAt: try #require(date(raw["read_at"])))
        }
        var server: ServerEntitlement?
        if let raw = json["server"] as? [String: Any] { server = ServerEntitlement(json: raw) }
        func bought(_ key: String) -> StoreEntitlement? {
            (json[key] as? [String: Any]).map { StoreEntitlement(productID: $0["product_id"] as! String, expiresAt: date($0["expires_at"])) }
        }
        let grace = ((json["grace_ms"] as? NSNumber)?.doubleValue ?? 0) / 1000
        let grant = (json["app_grant"] as? [String: Any]).map {
            EntitlementGrant(kind: .app, reason: $0["reason"] as! String, until: date($0["until"]), by: $0["by"] as? String)
        }
        let plans = ((json["plans"] as? [String: String]) ?? [:]).compactMapValues(PurchasePlan.init(rawValue:))
        let resolution = EntitlementRules.resolve(now: now, override: override, overrideReadable: json["override_readable"] as? Bool ?? false,
                                                  cache: cache, server: server, store: bought("store"), plan: { id, _ in plans[id] },
                                                  grace: grace, lastStore: bought("last_store"))
        let expect = try #require(json["expect"] as? [String: Any])
        let want = try #require(expect["answer"] as? [String: Any])
        let answer = override == nil || !(json["override_readable"] as? Bool ?? false) ? EntitlementRules.granted(resolution.answer, by: grant, now: now) : resolution.answer
        #expect(answer.isPremium == want["is_premium"] as? Bool, "\(name): is_premium")
        #expect(answer.state.rawValue == want["state"] as? String, "\(name): state")
        #expect(answer.productID == want["product_id"] as? String, "\(name): product_id")
        #expect(answer.plan?.rawValue == want["plan"] as? String, "\(name): plan")
        #expect(millis(answer.expiresAt) == (want["expires_at"] as? NSNumber)?.intValue, "\(name): expires_at")
        #expect(answer.willRenew == want["will_renew"] as? Bool, "\(name): will_renew")
        #expect(answer.source.rawValue == want["source"] as? String, "\(name): source")
        #expect(grantJSON(answer.grant) == want["grant"] as? NSDictionary, "\(name): grant")
        #expect(millis(answer.checkedAt) == (want["checked_at"] as? NSNumber)?.intValue, "\(name): checked_at")
        #expect(resolution.readsServer == expect["reads_server"] as? Bool, "\(name): reads_server")
        #expect(resolution.writesCache == expect["writes_cache"] as? Bool, "\(name): writes_cache")
    }

    private func length(_ json: Any?) throws -> PurchasePeriod? {
        guard let object = json as? [String: Any] else { return nil }
        let paywall: [String: Any] = ["offerings": ["default": ["packages": [["id": "p", "plan": "pass", "ios": "p", "pass_length": object]]]]]
        return try #require(try PurchaseCatalog(paywall: paywall).passLength(productID: "p"))
    }

    @Test(arguments: EntitlementCases.names(in: "pass-stack"))
    func passStack(_ name: String) throws {
        let json = try EntitlementCases.load(name, in: "pass-stack")
        let passes = try (try #require(json["passes"] as? [[String: Any]])).map {
            PurchasedPass(id: $0["id"] as! String, length: try length($0["pass_length"]), purchasedAt: try #require(date($0["purchased_at"])),
                          isRevoked: $0["revoked"] as! Bool)
        }
        #expect(PurchasedPass.ends(of: passes).map(millis) == (json["expect"] as? [Any])?.map { ($0 as? NSNumber)?.intValue })
    }

    @Test(arguments: EntitlementCases.names(in: "purchase-end"))
    func purchaseEnd(_ name: String) throws {
        let json = try EntitlementCases.load(name, in: "purchase-end")
        let plan = try #require((json["plan"] as? String).flatMap(PurchasePlan.init(rawValue:)))
        let sold = PurchaseCatalog(offerings: ["default": [.init(id: "p", plan: plan, ios: "p", passLength: try length(json["pass_length"]))]])
        let expect = try #require(json["expect"] as? [String: Any])
        let want: PurchaseEnd = switch expect["kind"] as? String {
        case "never": .never
        case "unknown": .unknown
        default: .at(try #require(date(expect["at"])))
        }
        #expect(sold.end(productID: "p", purchasedAt: date(json["purchased_at"]), expiresAt: date(json["expires_at"])) == want)
    }
}
