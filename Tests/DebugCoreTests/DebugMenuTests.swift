import AppEnvironment
import DebugCore
import Foundation
import Testing

@MainActor
final class FakeDebugConnection: DebugConnection {
    var reason: AppEnvironment.Reason
    var marks: Set<String>
    var marksAfterRefresh: Set<String>?
    var hasSessions = false
    var isInternalDevice = false
    var events: [DebugEvent] = []
    var applied: [(DebugOverrides, Bool, DebugOverrideKind?)] = []
    var resets: [String] = []
    var refreshes = 0
    var renewed = 0
    var presented: [String] = []
    var previews: [String] = []
    var claimOK = true
    var asksForRefunds = true
    var refunds = 0
    var refundable: UInt64? = 7
    var cleared: [Bool] = []

    init(reason: AppEnvironment.Reason, marks: Set<String> = []) {
        self.reason = reason
        self.marks = marks
    }

    func refresh() async {
        refreshes += 1
        if let marksAfterRefresh { marks = marksAfterRefresh }
    }

    func board(_ id: String) async -> [DebugRow] { [DebugRow("id", id)] }

    func export(overrides: DebugOverrides, readsOverrides: Bool) async -> DebugExport {
        DebugExport(exportedAt: Date(timeIntervalSince1970: 0), sdk: "swift-app-sdk/0.26.0", environment: AppEnvironment(reason: reason),
                    appVersion: "1.0", build: "1", installID: "install-1", personID: nil, device: nil, marks: marks.sorted(), segments: [],
                    priceTier: nil, entitlement: .none, set: nil, overrides: overrides, readsOverrides: readsOverrides, offers: [], traces: [],
                    events: [])
    }

    func sandboxPurchaseToRefund() async -> UInt64? {
        refunds += 1
        return refundable
    }

    func products() -> [String] { ["annual", "monthly"] }
    func experiments() -> [DebugExperiment] { [DebugExperiment(id: "layout", variants: ["a", "b"])] }
    func campaigns() -> [DebugCampaign] { [] }
    func present(campaign: String) async { presented.append("campaign:" + campaign) }
    func placements() async -> [String] { ["onboarding_end"] }
    func screens() async -> [String] { ["paywall_a"] }
    func present(placement: String) async { presented.append("placement:" + placement) }
    func present(screen: String, placement: String) async { presented.append("screen:\(screen)@\(placement)") }
    func explain(placement: String) async -> [DebugRow] { [] }
    func clearOffers(includingServer: Bool) async { cleared.append(includingServer) }
    func resetSDK(_ id: String) async { resets.append(id) }
    func renewInstall() { renewed += 1 }
    func apply(_ overrides: DebugOverrides, readsOverrides: Bool, changed: DebugOverrideKind?) { applied.append((overrides, readsOverrides, changed)) }
    func setInternalDevice(_ on: Bool) { isInternalDevice = on }
    func preview(_ url: URL) -> Bool { previews.append(url.absoluteString); return true }
    func preview(payload: String) -> Bool { previews.append(payload); return true }
    func claimOwner(_ url: URL) async -> Bool { claimOK }
    func record(_ event: DebugEvent) { events.append(event) }
}

@MainActor
final class Terminations {
    var count = 0
}

@MainActor
func makeMenu(_ connection: FakeDebugConnection, store: MemoryDebugOverrideStore = MemoryDebugOverrideStore(), resets: [DebugReset] = [],
              scenarios: [DebugScenario] = [], terminations: Terminations = Terminations()) -> DebugMenu {
    DebugMenu(connection: connection, store: store, resets: resets, scenarios: scenarios, text: DebugText(japanese: true),
              deviceNow: { Date(timeIntervalSince1970: 1_800_000_000) }, terminate: { terminations.count += 1 })
}

@MainActor
struct DebugMenuTests {
    @Test func storeBuildWithoutMarkNeverOpens() async {
        let connection = FakeDebugConnection(reason: .appStore)
        let menu = makeMenu(connection)
        for via in DebugOpening.allCases { #expect(await menu.open(via: via) == false) }
        #expect(menu.isOpen == false)
        #expect(connection.events.isEmpty)
    }

    @Test func storeBuildLinkReadsTheGroupsBeforeDeciding() async {
        let connection = FakeDebugConnection(reason: .appStore)
        connection.marksAfterRefresh = ["internal_tester"]
        let menu = makeMenu(connection)
        #expect(await menu.open(via: .link))
        #expect(connection.refreshes == 1)
        #expect(connection.events == [.menuOpened(.link)])
        #expect(menu.items.allSatisfy { $0.group == .read })
    }

    @Test func storeBuildTapUsesTheMarkReadBefore() async {
        let connection = FakeDebugConnection(reason: .appStore, marks: ["internal_owner"])
        let menu = makeMenu(connection)
        #expect(await menu.open(via: .shake) == false)
        #expect(await menu.open(via: .tap))
        #expect(connection.refreshes == 1)
    }

    @Test func overridesNeedTheOverrideGroup() async {
        let connection = FakeDebugConnection(reason: .testFlight)
        let store = MemoryDebugOverrideStore()
        let menu = makeMenu(connection, store: store)
        menu.setEntitlement(.premium)
        #expect(store.overrides == .none)
        connection.marks = ["internal_tester"]
        menu.updateVisibility()
        menu.setEntitlement(DebugEntitlementOverride(kind: .premium, productID: "annual"))
        #expect(store.overrides.entitlement?.productID == "annual")
        #expect(connection.applied.last?.2 == .entitlement)
        #expect(connection.events.last == .overrideChanged(.entitlement, value: "premium:annual"))
        #expect(menu.summary == "テスト用に変更中: Premium（annual）")
        #expect(menu.isChanged)
    }

    @Test(arguments: [
        (AppEnvironment.Reason.debugBuild, Set<String>(), true), (.testFlight, ["internal_tester"], true),
        (.testFlight, [], false), (.appStore, ["internal_owner"], false),
    ] as [(AppEnvironment.Reason, Set<String>, Bool)])
    func aRefundIsAskedOnlyWhereTheMenuOverrides(_ reason: AppEnvironment.Reason, _ marks: Set<String>, _ asks: Bool) async {
        let connection = FakeDebugConnection(reason: reason, marks: marks)
        let menu = makeMenu(connection)
        #expect(menu.items.contains { $0.id == "debug.purchase.refund" } == asks)
        await menu.askForRefund()
        #expect(menu.purchaseToRefund == (asks ? 7 : nil))
        #expect(connection.refunds == (asks ? 1 : 0))
        await menu.resetEverything()
        #expect(connection.refunds == (asks ? 1 : 0))
    }

    @Test func theRefundKeepsItsAnswerAndIsAskedOnceAtATime() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let menu = makeMenu(connection)
        await menu.askForRefund()
        await menu.askForRefund()
        #expect(connection.refunds == 1)
        menu.endRefund(nil)
        menu.endRefund(.requested)
        #expect(menu.refundResult == .requested)
        #expect(!menu.isAskingForRefund && menu.purchaseToRefund == nil)
        connection.refundable = nil
        await menu.askForRefund()
        #expect(menu.refundResult == .nothing)
        #expect(!menu.isAskingForRefund)
        connection.refundable = 8
        await menu.askForRefund()
        #expect(menu.refundResult == nil)
        menu.close()
        #expect(!menu.isAskingForRefund && menu.purchaseToRefund == nil)
        #expect(Set(DebugRefundResult.allCases.map(menu.text.refund)).count == DebugRefundResult.allCases.count)
    }

    @Test func losingTheMarkStopsReadingButKeepsTheSaved() {
        let connection = FakeDebugConnection(reason: .testFlight, marks: ["internal_tester"])
        let store = MemoryDebugOverrideStore(DebugOverrides(clockOffset: 86_400))
        let menu = makeMenu(connection, store: store)
        #expect(connection.applied.first?.0.clockOffset == 86_400)
        connection.marks = []
        menu.updateVisibility()
        #expect(connection.applied.last?.0 == DebugOverrides.none)
        #expect(connection.applied.last?.1 == false)
        #expect(store.overrides.clockOffset == 86_400)
        #expect(menu.summary == "変更なし")
        #expect(!menu.isChanged)
    }

    @Test func clockChanges() {
        let connection = FakeDebugConnection(reason: .simulator)
        let menu = makeMenu(connection)
        menu.changeClock(.add(seconds: 86_400))
        menu.changeClock(.add(seconds: 172_800))
        #expect(menu.overrides.clockOffset == 259_200)
        #expect(menu.summary == "テスト用に変更中: 日付 +3日")
        menu.changeClock(.set(at: Date(timeIntervalSince1970: 1_800_003_600.9)))
        #expect(menu.overrides.clockOffset == 3600)
        menu.changeClock(.reset)
        #expect(menu.overrides.clockOffset == 0)
        #expect(connection.events.last == .overrideChanged(.clock, value: "off"))
    }

    @Test func onboardingResetChains() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let ran = Ran()
        let menu = makeMenu(connection, resets: [DebugReset(id: "onboarding", title: "Onboarding") { await ran.add("onboarding") }])
        await menu.reset("onboarding")
        #expect(await ran.list == ["onboarding"])
        #expect(connection.resets == ["first_launch", "campaign.counts"])
        #expect(connection.events == [.reset(id: "debug.reset.onboarding")])
    }

    @Test func resetEverythingErasesAllRenewsAndCloses() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let store = MemoryDebugOverrideStore(DebugOverrides(entitlement: .free))
        let terminations = Terminations()
        let ran = Ran()
        let menu = makeMenu(connection, store: store, resets: [DebugReset(id: "records", title: "Records") { await ran.add("records") }],
                            terminations: terminations)
        await menu.resetEverything()
        #expect(await ran.list == ["records"])
        #expect(connection.resets == ["campaign.counts", "campaign.sides", "campaign.set", "entitlement.cache", "offers", "first_launch"])
        #expect(store.overrides == .none)
        #expect(connection.renewed == 1)
        #expect(terminations.count == 1)
    }

    @Test func scenariosOnlyInDevelopmentBuilds() async {
        let connection = FakeDebugConnection(reason: .testFlight, marks: ["internal_tester"])
        let menu = makeMenu(connection, scenarios: [DebugScenario(id: "day_3", title: "Day 3") { $0.overrideEntitlement(.premium) }])
        await menu.start(DebugLaunch(scenario: "day_3"))
        #expect(menu.overrides == .none)
        #expect(!menu.items.contains { $0.group == .development })
    }

    @Test func launchScenarioAppliesWithoutClosing() async {
        let connection = FakeDebugConnection(reason: .simulator)
        let terminations = Terminations()
        let menu = makeMenu(connection, scenarios: [DebugScenario(id: "day_3", title: "Day 3") { context in
            context.fixClock(at: Date(timeIntervalSince1970: 1_800_259_200))
            context.overrideEntitlement(.premium)
            context.simulatePurchases(true)
        }], terminations: terminations)
        await menu.start(DebugLaunch(opensMenu: true, scenario: "day_3"))
        #expect(menu.overrides == DebugOverrides(entitlement: .premium, purchaseSimulation: true, clockOffset: 259_200))
        #expect(terminations.count == 0)
        #expect(menu.isOpen)
        #expect(connection.events.contains(.scenarioApplied(id: "day_3")))
        #expect(connection.events.contains(.menuOpened(.launch)))
        await menu.apply(scenario: "day_3")
        #expect(terminations.count == 1)
    }

    @Test func unknownScenarioIsShownOnTheBoard() async {
        let connection = FakeDebugConnection(reason: .simulator)
        let menu = makeMenu(connection)
        await menu.start(DebugLaunch(scenario: "nope"))
        #expect(await menu.board(DebugItemID.boardState).contains(DebugRow("見つからないシナリオ", "nope")))
    }

    @Test func simulatedPurchaseQuestion() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let menu = makeMenu(connection)
        async let choice = menu.askPurchase(productID: "annual")
        while menu.question == nil { await Task.yield() }
        #expect(menu.question == .purchase(productID: "annual"))
        menu.answer(DebugPurchaseChoice.pending.rawValue)
        #expect(await choice == .pending)
        #expect(menu.question == nil)
        async let restore = menu.askRestore()
        while menu.question == nil { await Task.yield() }
        menu.answer(nil)
        #expect(await restore == .failed)
    }

    @Test func links() async {
        let connection = FakeDebugConnection(reason: .testFlight)
        let menu = makeMenu(connection)
        #expect(menu.handle(URL(string: "https://example.com/app/preview/camp%3Dpaywall")!) == false)
        connection.marks = ["internal_tester"]
        #expect(menu.handle(URL(string: "https://example.com/app/preview/camp%3Dpaywall")!))
        #expect(connection.previews.count == 1)
        #expect(menu.handle(URL(string: "https://example.com/other")!) == false)
    }

    @Test func ownerClaimOpensTheMenuAfterTheMarkArrives() async {
        let connection = FakeDebugConnection(reason: .appStore)
        connection.marksAfterRefresh = ["internal_owner"]
        let menu = makeMenu(connection)
        #expect(menu.handle(URL(string: "https://example.com/app/owner-claim/abcdefabcdefabcdefabcdefabcdefab")!))
        while !menu.isOpen { await Task.yield() }
        #expect(menu.visibility.shows(.read))
    }

    @Test func sourceChangeErasesAndCloses() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let terminations = Terminations()
        let menu = makeMenu(connection, terminations: terminations)
        await menu.setSource(.staging)
        #expect(menu.overrides.source == .staging)
        #expect(connection.resets == ["campaign.set", "campaign.counts", "entitlement.cache"])
        #expect(terminations.count == 1)
    }

    @Test func clearOffersUsesTheServerOnlyWithAMark() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let menu = makeMenu(connection)
        await menu.clearOffers()
        connection.marks = ["internal_tester"]
        await menu.clearOffers()
        #expect(connection.cleared == [false, true])
    }

    @Test func exportAddsRecords() async {
        let connection = FakeDebugConnection(reason: .debugBuild)
        let menu = makeMenu(connection)
        menu.records.events.append(DebugLoggedEvent(name: "app_open", at: Date(timeIntervalSince1970: 0), props: [:], debug: false))
        let export = await menu.export()
        #expect(export.events.map(\.name) == ["app_open"])
        #expect(export.readsOverrides)
    }
}

actor Ran {
    var list: [String] = []
    func add(_ id: String) { list.append(id) }
}
