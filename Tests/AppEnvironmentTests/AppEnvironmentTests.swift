import AppEnvironment
import Foundation
import Testing

final class MemoryStore: AppEnvironmentStore, @unchecked Sendable {
    var value: AppEnvironment.StoreEnvironment?
    var verifiedStoreEnvironment: AppEnvironment.StoreEnvironment? {
        get { value }
        set { value = newValue }
    }
}

struct AppEnvironmentTests {
    static func facts(debug: Bool = false, simulator: Bool = false, profile: Bool = false, receipt: String? = "receipt") -> AppBuildFacts {
        AppBuildFacts(isDebugBuild: debug, isSimulator: simulator, hasEmbeddedProvisioningProfile: profile, receiptName: receipt)
    }

    static func resolve(_ facts: AppBuildFacts, _ store: AppEnvironment.StoreEnvironment?) -> AppEnvironment.Reason {
        AppEnvironment.resolve(isDebugBuild: facts.isDebugBuild, isSimulator: facts.isSimulator,
                               hasEmbeddedProvisioningProfile: facts.hasEmbeddedProvisioningProfile,
                               storeEnvironment: store, receiptName: facts.receiptName).reason
    }

    @Test func debugAndSimulatorAreSandboxWhateverTheStoreSays() {
        #expect(Self.resolve(Self.facts(debug: true), .production) == .debugBuild)
        #expect(Self.resolve(Self.facts(simulator: true), .production) == .simulator)
    }

    @Test func appTransactionDecides() {
        #expect(Self.resolve(Self.facts(), .production) == .appStore)
        #expect(Self.resolve(Self.facts(), .xcode) == .xcode)
        #expect(Self.resolve(Self.facts(), .sandbox) == .testFlight)
        #expect(Self.resolve(Self.facts(profile: true), .sandbox) == .developmentSigned)
    }

    @Test func withoutAppTransactionTheBuildShapeDecides() {
        #expect(Self.resolve(Self.facts(profile: true), nil) == .developmentSigned)
        #expect(Self.resolve(Self.facts(receipt: "sandboxReceipt"), nil) == .testFlight)
        #expect(Self.resolve(Self.facts(), nil) == .appStore)
    }

    @Test func onlyStoreBuildsAreProduction() {
        let production = AppEnvironment.Reason.allCases.filter { AppEnvironment(reason: $0).value == .production }
        #expect(production == [.appStore, .playStore])
    }

    @Test func channelAndHeaderFollowTheReason() {
        #expect(AppEnvironment(reason: .appStore).channel == "appstore")
        #expect(AppEnvironment(reason: .testFlight).channel == "testflight")
        #expect(AppEnvironment(reason: .simulator).channel == "debug")
        #expect(AppEnvironment(reason: .playTest).channel == "play_test")
        #expect(AppEnvironment(reason: .simulator).header == "sandbox/simulator")
        #expect(AppEnvironment(reason: .appStore).header == "production/app_store")
    }

    @Test func storeEnvironmentReadsAppleRawValues() {
        #expect(AppEnvironment.storeEnvironment(rawValue: "Production") == .production)
        #expect(AppEnvironment.storeEnvironment(rawValue: "Sandbox") == .sandbox)
        #expect(AppEnvironment.storeEnvironment(rawValue: "Xcode") == .xcode)
        #expect(AppEnvironment.storeEnvironment(rawValue: "LocalTesting") == nil)
    }

    @Test func refreshKeepsTheVerifiedValueForTheNextLaunch() async {
        let store = MemoryStore()
        let facts = Self.facts(receipt: "sandboxReceipt")
        #expect(AppEnvironment.current(store: store, build: facts).reason == .testFlight)
        let refreshed = await AppEnvironment.refresh(store: store, build: facts, verify: { .production })
        #expect(refreshed.reason == .appStore)
        #expect(AppEnvironment.current(store: store, build: facts).reason == .appStore)
    }

    @Test func refreshDoesNotAskTheStoreOnTheSimulator() async {
        let store = MemoryStore()
        let refreshed = await AppEnvironment.refresh(store: store, build: Self.facts(simulator: true), verify: { .production })
        #expect(refreshed.reason == .simulator)
        #expect(store.value == nil)
    }
}
