import CampaignAppGrowStack
import CampaignCore
import ConfigCore
import ConfigTesting
import Foundation
import Testing

private let set = Data(#"""
{"schema_version":1,"project":"gamification-app","version":3,"published_at":0,
 "flags":{"paywall.screen":{"type":"string","default":"paywall_current_v1"},
          "trial.headline":{"type":"text","default":{"ja":"2日間"}}},
 "experiments":[{"id":"paywall-screen-test","layer":"paywall","variants":[
   {"name":"current","weight":1,"values":{"paywall.screen":"paywall_current_v1"}},
   {"name":"dark_gold","weight":1,"values":{"paywall.screen":"paywall_dark_gold_v1"}}],
   "starts_at":"2026-01-01T00:00:00Z","ends_at":null}]}
"""#.utf8)

struct CampaignParamsConfigTests {
    @Test func campaignsReadParametersFromTheConfigAndExposeThemAsAScreen() {
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: set),
                               context: ConfigContext(appVersion: "3.3.0", build: "330", channel: "appstore", lang: "ja",
                                                      firstSeenAt: Date(timeIntervalSince1970: 0)),
                               assignment: ConfigAssignment(id: "inst-1", source: .appTransaction),
                               now: Date(timeIntervalSince1970: 1_800_000_000), record: sink.record)
        let params = CampaignParams.config { config }
        #expect(params.read("trial.headline", .text) == "2日間")
        let screen = params.read("paywall.screen", .string)
        #expect(screen == "paywall_current_v1" || screen == "paywall_dark_gold_v1")
        #expect(sink.events.isEmpty)
        params.expose("paywall.screen")
        #expect(sink.events.first?.parameters["surface"] == .string("screen"))
        #expect(sink.events.first?.parameters["key"] == .string("paywall.screen"))
        #expect(CampaignParams.config { nil }.read("paywall.screen", .string) == nil)
    }
}
