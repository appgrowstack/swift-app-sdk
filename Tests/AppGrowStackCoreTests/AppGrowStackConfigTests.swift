import AppGrowStackCore
import ConfigCore
import ConfigTesting
import Foundation
import Testing

private func stack(http: FakeHTTP, store: MemoryAppGrowStackSegmentStore) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", installID: "i1", app: app, storage: MemoryAppGrowStackStorage(),
                 deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http, segmentStore: store,
                 now: { Date(timeIntervalSince1970: 1_800_000_000) })
}

private let set = Data(#"{"schema_version":1,"project":"gamification-app","version":9,"published_at":0,"flags":{"paywall.cta":{"type":"text","default":{"ja":"続ける"}}}}"#.utf8)

struct AppGrowStackConfigTests {
    @Test func theSegmentsAnswerKeepsThePriceExperiment() async {
        let http = FakeHTTP()
        http.answer = (200, #"{"segments":[],"price_tier":"t4800","price_experiment":{"experiment":"pricing-tier-up","variant":"up","layer":"pricing","propensity":0.5}}"#)
        let store = MemoryAppGrowStackSegmentStore()
        let s = stack(http: http, store: store)
        #expect(await s.refreshSegments())
        #expect(s.priceExperiment == AppGrowStackPriceExperiment(experiment: "pricing-tier-up", variant: "up", layer: "pricing", propensity: 0.5))
        http.answer = (200, #"{"segments":[],"price_tier":"t6000","price_experiment":null}"#)
        #expect(await s.refreshSegments(force: true))
        #expect(s.priceExperiment == nil)
    }

    @Test func startingConfigInstallsItAndThePricePaywallSendsOneExposure() async {
        let store = MemoryAppGrowStackSegmentStore(membership: AppGrowStackSegmentMembership(
            ids: ["power_free"], priceTier: "t4800",
            priceExperiment: AppGrowStackPriceExperiment(experiment: "pricing-tier-up", variant: "up", layer: "pricing", propensity: 0.5),
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)))
        let s = stack(http: FakeHTTP(), store: store)
        let sink = RecordingConfigSink()
        let before = RemoteConfigValues.current
        defer { RemoteConfigValues.current = before }
        let config = s.startConfig(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: set),
                                   assignment: ConfigAssignment(id: "tx_1", source: .appTransaction), record: sink.record)
        #expect(RemoteConfigValues.current === config)
        #expect(config.text("paywall.cta", default: "x") == "続ける")
        s.exposePriceTier(config)
        s.exposePriceTier(config)
        #expect(sink.events.count == 1)
        #expect(sink.events.first?.name == "experiment_exposed")
        #expect(sink.events.first?.parameters == [
            "experiment": .string("pricing-tier-up"), "variant": .string("up"), "layer": .string("pricing"),
            "key": .string("pricing.tier"), "set_version": .int(9), "propensity": .double(0.5), "policy_version": .int(9),
            "assignment_source": .string("app_transaction"), "surface": .string("price"),
        ])
    }

    @Test func withoutAPriceExperimentNothingIsSent() {
        let s = stack(http: FakeHTTP(), store: MemoryAppGrowStackSegmentStore(membership: AppGrowStackSegmentMembership(
            ids: [], priceTier: "t6000", fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))))
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: set), context: s.configContext,
                               assignment: ConfigAssignment(id: "tx_1", source: .appTransaction), record: sink.record)
        s.exposePriceTier(config)
        #expect(sink.events.isEmpty)
    }
}
