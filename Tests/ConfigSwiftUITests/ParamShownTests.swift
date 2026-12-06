import ConfigCore
import ConfigTesting
import Foundation
import SwiftUI
import Testing
@testable import ConfigSwiftUI

private let set = Data(#"""
{"schema_version":1,"project":"gamification-app","version":12,"published_at":0,
 "flags":{"paywall.cta":{"type":"text","default":{"ja":"続ける","en":"Continue"}},
          "paywall.cta_bg":{"type":"color","default":"#FF7A00"}},
 "experiments":[{"id":"paywall-cta-start-free","layer":"paywall","variants":[
   {"name":"control","weight":50,"values":{"paywall.cta":{"ja":"続ける"},"paywall.cta_bg":"#FF7A00"}},
   {"name":"start_now","weight":50,"values":{"paywall.cta":{"ja":"ごほうびを始める"},"paywall.cta_bg":{"light":"#E85D00","dark":"#FF9A40"}}}],
   "starts_at":"2026-12-08T00:00:00+09:00","ends_at":null}]}
"""#.utf8)

private func config(lang: String, sink: RecordingConfigSink) -> RemoteConfigValues {
    RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: set),
              context: ConfigContext(appVersion: "3.4.0", build: "340", channel: "appstore", lang: lang,
                                     firstSeenAt: Date(timeIntervalSince1970: 1_796_000_000)),
              assignment: ConfigAssignment(id: "A1B2C3D4-0000-4000-8000-000000000001", source: .appTransaction),
              now: Date(timeIntervalSince1970: 1_796_900_000), record: sink.record)
}

struct ParamShownTests {
    @Test func showingTheTextAndTheColorSendsOneExposureForTheExperiment() {
        let sink = RecordingConfigSink()
        let config = config(lang: "ja", sink: sink)
        #expect(ParamShown.text("paywall.cta", in: config) == "ごほうびを始める")
        #expect(ParamShown.color("paywall.cta_bg", in: config) == ConfigColor(light: "#E85D00", dark: "#FF9A40"))
        #expect(sink.events.map(\.name) == ["experiment_exposed"])
        #expect(sink.events.first?.parameters["key"] == .string("paywall.cta"))
        #expect(sink.events.first?.parameters["surface"] == .string("param"))
    }

    @Test func aMissingLanguageShowsTheAppTextAndSendsNothing() {
        let sink = RecordingConfigSink()
        #expect(ParamShown.text("paywall.cta", in: config(lang: "ko", sink: sink)) == nil)
        #expect(sink.events.isEmpty)
    }

    @Test func withoutAConfigTheAppDefaultIsShown() {
        #expect(ParamShown.text("paywall.cta", in: nil) == nil)
        #expect(ParamShown.color("paywall.cta_bg", in: nil) == nil)
    }

    @MainActor @Test func viewsBuildWithBothDefaultKinds() {
        _ = Text(param: "paywall.cta", default: "続ける")
        _ = Text(param: "paywall.cta", default: String("続ける"))
        _ = Text(param: "paywall.cta", default: LocalizedStringKey("paywall_cta"))
        _ = Color(param: "paywall.cta_bg", default: .orange)
        _ = Color(ConfigColor(light: "#E85D00", dark: "#FF9A40")!)
        _ = EmptyView().exposesParam("paywall.cta", "paywall.cta_bg")
    }
}
