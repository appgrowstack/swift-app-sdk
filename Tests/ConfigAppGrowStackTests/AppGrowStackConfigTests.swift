import AppEnvironment
import AppGrowStackCore
import ConfigAppGrowStack
import ConfigCore
import ConfigTesting
import Foundation
import RulesCore
import Testing

private func stack(store: MemoryAppGrowStackMeStore) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "i1", assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.3.0", build: "120", environment: AppEnvironment(reason: .appStore), lang: "ja", region: "JP"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: FakeHTTP([]),
                 meStore: store, now: { Date(timeIntervalSince1970: 1_800_000_000) })
}

private let set = Data(#"{"schema_version":1,"project":"gamification-app","version":9,"published_at":0,"flags":{"paywall.cta":{"type":"text","default":{"ja":"続ける"}}}}"#.utf8)

struct AppGrowStackConfigTests {
    @Test func startingConfigInstallsItAndThePricePaywallSendsOneExposure() async {
        let store = MemoryAppGrowStackMeStore(saved: AppGrowStackMeSaved(price: .init(
            value: AppGrowStackPrice(tier: "t4800", experiment: AppGrowStackPriceExperiment(experiment: "pricing-tier-up", variant: "up",
                                                                                            layer: "pricing", propensity: 0.5)),
            readAt: Date(timeIntervalSince1970: 1_800_000_000))))
        let s = stack(store: store)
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
        let s = stack(store: MemoryAppGrowStackMeStore(saved: AppGrowStackMeSaved(price: .init(
            value: AppGrowStackPrice(tier: "t6000"), readAt: Date(timeIntervalSince1970: 1_800_000_000)))))
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: set), context: s.configContext,
                               assignment: ConfigAssignment(id: "tx_1", source: .appTransaction), record: sink.record)
        s.exposePriceTier(config)
        #expect(sink.events.isEmpty)
    }
}
