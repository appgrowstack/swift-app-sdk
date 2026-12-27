import AppEnvironment
import DebugCore
import Foundation
import Testing

struct DebugOverridesTests {
    @Test func savedOverridesAreNotReadWithoutTheOverrideGroup() {
        let store = MemoryDebugOverrideStore(DebugOverrides(entitlement: .premium, clockOffset: 3600))
        let state = DebugOverridesState(store: store, visibility: .resolve(reason: .appStore, marks: ["internal_tester"]))
        #expect(state.effective == .none)
        #expect(state.envelope == nil)
        #expect(state.saved.entitlement == .premium)
        state.visibility = .resolve(reason: .testFlight, marks: ["internal_owner"])
        #expect(state.effective.entitlement == .premium)
        #expect(state.envelope == DebugEnvelope(kinds: [.entitlement, .clock], clockOffset: 3600))
    }

    @Test func envelopeLeavesOutAZeroClock() {
        let state = DebugOverridesState(store: MemoryDebugOverrideStore(DebugOverrides(purchaseSimulation: true)),
                                        visibility: .resolve(reason: .debugBuild, marks: []))
        #expect(state.envelope == DebugEnvelope(kinds: [.purchase], clockOffset: nil))
    }

    @Test func userDefaultsStoreKeepsAndClears() throws {
        let defaults = try #require(UserDefaults(suiteName: "debug-store-\(UUID().uuidString)"))
        let store = UserDefaultsDebugOverrideStore(defaults: defaults)
        store.overrides = DebugOverrides(entitlement: DebugEntitlementOverride(kind: .expired, productID: "annual"), experiments: ["a": "b"],
                                         source: .local(URL(string: "http://127.0.0.1:8787")!))
        #expect(UserDefaultsDebugOverrideStore(defaults: defaults).overrides.entitlement?.productID == "annual")
        #expect(UserDefaultsDebugOverrideStore(defaults: defaults).overrides.source == .local(URL(string: "http://127.0.0.1:8787")!))
        store.overrides = .none
        #expect(defaults.data(forKey: UserDefaultsDebugOverrideStore.key) == nil)
    }

    @Test func freeHasNoProduct() {
        #expect(DebugEntitlementOverride(kind: .free, productID: "annual").productID == nil)
    }
}

struct DebugItemsTests {
    @Test func itemsFollowTheDesignOrder() {
        let ids = DebugItems.all(resets: ["records", "onboarding"], scenarios: ["offer_step"], sessions: false, refunds: false).map(\.id)
        #expect(ids == [
            "debug.entitlement.override", "debug.reset.onboarding", "debug.clock.offset", "debug.purchase.simulate", "debug.experiment.pin",
            "debug.reset.overrides", "debug.present.placement", "debug.present.screen", "debug.present.campaign", "debug.present.link",
            "debug.reset.records", "debug.offers.clear", "debug.reset.campaign.counts", "debug.reset.first_launch", "debug.reset.campaign.sides",
            "debug.reset.offers", "debug.reset.entitlement.cache", "debug.reset.campaign.set", "debug.reset.everything", "debug.internal_device",
            "debug.export", "debug.board.entitlement", "debug.board.traces", "debug.board.explain", "debug.board.events", "debug.board.campaigns",
            "debug.board.offers", "debug.board.set", "debug.board.state", "debug.source", "debug.scenario.offer_step",
        ])
    }

    @Test func theRefundIsUnderTheTestPurchasesOnlyWhereItCanBeAsked() {
        let ids = DebugItems.all(resets: [], scenarios: [], sessions: false, refunds: true).map(\.id)
        #expect(ids.firstIndex(of: "debug.purchase.refund") == ids.firstIndex(of: "debug.purchase.simulate")! + 1)
        #expect(!DebugItems.all(resets: [], scenarios: [], sessions: false, refunds: false).map(\.id).contains("debug.purchase.refund"))
    }

    @Test func sessionsBoardOnlyWithSessions() {
        let ids = DebugItems.all(resets: [], scenarios: [], sessions: true, refunds: false).map(\.id)
        #expect(ids.firstIndex(of: "debug.board.sessions") == ids.firstIndex(of: "debug.board.set")! + 1)
    }

    @Test(arguments: [
        (AppEnvironment.Reason.appStore, Set<String>(), 0),
        (.appStore, ["internal_tester"], 10),
        (.testFlight, [], 10),
        (.testFlight, ["internal_tester"], 28),
        (.debugBuild, [], 30),
    ] as [(AppEnvironment.Reason, Set<String>, Int)])
    func visibleItemsByBuildAndMark(_ reason: AppEnvironment.Reason, _ marks: Set<String>, _ count: Int) {
        let items = DebugItems.all(resets: ["onboarding"], scenarios: ["day_3"], sessions: false, refunds: false)
        #expect(DebugItems.visible(items, for: .resolve(reason: reason, marks: marks)).count == count)
    }

    @Test func onboardingResetAlsoErasesFirstLaunchAndCounts() {
        #expect(DebugResets.chain("onboarding", registered: ["onboarding"]) == ["onboarding", "first_launch", "campaign.counts"])
        #expect(DebugResets.chain("records", registered: ["onboarding", "records"]) == ["records"])
    }

    @Test func ids() {
        #expect(DebugReset.isID("records"))
        #expect(!DebugReset.isID("Records"))
        #expect(!DebugReset.isID("campaign.counts"))
        #expect(DebugScenario.isID("offer-step_2"))
        #expect(!DebugScenario.isID("2nd"))
    }
}

struct DebugLaunchTests {
    let keys = DebugLaunchKeys(openArgument: "-Open", scenarioArgument: "-Scenario", scenarioEnvironment: "SCENARIO", previewArgument: "-Preview")

    @Test func readsArguments() {
        let launch = DebugLaunch.read(arguments: ["app", "-Open", "-Scenario", "day_3", "-Preview", "camp=paywall"], environment: [:], keys: keys)
        #expect(launch == DebugLaunch(opensMenu: true, scenario: "day_3", preview: "camp=paywall"))
    }

    @Test func readsEnvironmentAndFalseValues() {
        let launch = DebugLaunch.read(arguments: ["app", "-Open", "NO"], environment: ["SCENARIO": "offer"], keys: keys)
        #expect(launch == DebugLaunch(opensMenu: false, scenario: "offer"))
        #expect(DebugLaunch.read(arguments: ["app"], environment: ["SCENARIO": ""], keys: keys) == .none)
    }

    @Test func links() {
        #expect(DebugLink(URL(string: "https://example.com/app/debug")!) == .open)
        #expect(DebugLink(URL(string: "https://example.com/app/preview/a%3Db")!) == .preview)
        #expect(DebugLink(URL(string: "https://example.com/app/owner-claim/abc")!) == .ownerClaim)
        #expect(DebugLink(URL(string: "http://example.com/app/debug")!) == nil)
        #expect(DebugLink(URL(string: "https://example.com/app/debugger")!) == nil)
    }
}

struct DebugEventTests {
    @Test func parameters() {
        #expect(DebugEvent.menuOpened(.shake).parameters == ["via": "shake"])
        #expect(DebugEvent.overrideChanged(.entitlement, value: "premium:com.app.annual").parameters
            == ["kind": "entitlement", "value": "premium:com.app.annual"])
        #expect(DebugEvent.overrideChanged(.clock, value: "日 本").parameters["value"] == "off")
        #expect(DebugEvent.scenarioApplied(id: "offer-step").parameters == ["id": "offer_step"])
        #expect(DebugEvent.reset(id: "debug.reset.onboarding").name == "debug_reset")
    }

    @Test func logsKeepTheNewestFirst() {
        let log = DebugLog<Int>(capacity: 3)
        (1...5).forEach(log.append)
        #expect(log.recent == [5, 4, 3])
    }

    @Test func tracesHideFreeText() {
        let records = DebugRecords()
        records.record(trace: .object(["steps": .array([.object(["detail": .object(["got": .string("my habit"), "want": .int(3)])])])]))
        #expect(records.traces.recent.first == .object(["steps": .array([.object(["detail": .object(["got": .string("<文字列 8文字>"),
                                                                                                         "want": .int(3)])])])]))
    }
}

struct DebugExportTests {
    @Test func everyRequiredKeyIsWrittenWithNulls() throws {
        let export = DebugExport(
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000), sdk: "swift-app-sdk/0.26.0", environment: AppEnvironment(reason: .testFlight),
            appVersion: "1.2.0", build: "45", installID: "install-1234", personID: nil, device: nil, marks: ["paid", "internal_tester"],
            segments: ["paid"], priceTier: nil, entitlement: .none, set: nil,
            overrides: DebugOverrides(clockOffset: 259_200, experiments: ["paywall_layout": "b"]), readsOverrides: true, offers: [],
            traces: [], events: [DebugLoggedEvent(name: "app_open", at: Date(timeIntervalSince1970: 1_800_000_000), props: ["n": .int(1)],
                                                  debug: true)])
        let data = Data(export.text(timeZone: TimeZone(identifier: "Asia/Tokyo")!).utf8)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["exported_at", "sdk", "build", "ids", "marks", "segments", "price_tier", "entitlement", "set", "overrides",
                                     "offers", "traces", "events"])
        #expect(object["exported_at"] as? String == "2027-01-15T17:00:00+09:00")
        #expect(object["marks"] as? [String] == ["internal_tester"])
        #expect(object["set"] is NSNull)
        let ids = try #require(object["ids"] as? [String: Any])
        #expect(ids["person_id"] is NSNull)
        let entitlement = try #require(object["entitlement"] as? [String: Any])
        #expect(Set(entitlement.keys) == ["is_premium", "state", "source", "product_id", "plan", "expires_at", "will_renew", "checked_at", "grant"])
        let overrides = try #require(object["overrides"] as? [String: Any])
        #expect(overrides["clock_offset_s"] as? Int == 259_200)
        #expect(overrides["entitlement"] is NSNull)
        #expect(overrides["source"] is NSNull)
        let event = try #require((object["events"] as? [[String: Any]])?.first)
        #expect(event["debug"] as? Bool == true)
    }
}

struct DebugTextTests {
    @Test func offsets() {
        let ja = DebugText(japanese: true)
        #expect(ja.offset(259_200) == "+3日")
        #expect(ja.offset(3600) == "+1時間")
        #expect(DebugText(japanese: false).offset(-90) == "-90s")
        #expect(ja.offset(0) == "今日")
    }

    @Test func sectionsGroupTheItemsInOrder() {
        let sections = DebugItems.all(resets: ["onboarding"], scenarios: [], sessions: true, refunds: false).map(\.section)
        #expect(sections == sections.sorted { DebugSection.allCases.firstIndex(of: $0)! < DebugSection.allCases.firstIndex(of: $1)! })
    }

    @Test func appResetsSayWhatTheyErase() {
        let ja = DebugText(japanese: true)
        let records = DebugItem(id: "debug.reset.records", group: .override, section: .erase, kind: .reset("records"))
        let onboarding = DebugItem(id: "debug.reset.onboarding", group: .override, section: .main, kind: .reset("onboarding"))
        let names = ["records": "記録", "onboarding": "オンボーディング"]
        #expect(ja.title(records, resets: names, scenarios: [:]) == "記録を消す")
        #expect(ja.title(onboarding, resets: names, scenarios: [:]) == "オンボーディングをやり直す")
        #expect(DebugText(japanese: false).title(records, resets: ["records": "records"], scenarios: [:]) == "Erase records")
    }
}
