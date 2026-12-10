import ConfigCore
import ExperimentCore
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private let set = #"""
{"schema_version":1,"project":"p","version":4,"global_holdout":true,
 "flags":{"title":{"type":"string","default":"base","rules":[{"when":{"segment":"owner"},"value":"rule"}]},"other":{"type":"string","default":"o"}},
 "experiments":[{"id":"exp-title","layer":"copy","buckets":[0,1],"variants":[
   {"name":"control","weight":1,"values":{"title":"a"}},{"name":"bold","weight":1,"values":{"title":"b"}}],
   "starts_at":"2099-01-01T00:00:00Z","ends_at":null}]}
"""#

private func session(segments: Set<String> = []) -> ConfigSession {
    ConfigSession(set: Data(set.utf8), facts: [:], person: "p1", assignment: ConfigAssignment(id: "p1", source: .appTransaction),
                  internalDevice: false, segments: segments, now: now)
}

struct ConfigPreviewTests {
    @Test func aForcedVariantWinsOverRulesBucketsTheScheduleAndTheGlobalHoldout() {
        let s = session(segments: ["owner"])
        #expect(s.read("title", as: .string, fallback: .string("x")).value == .string("rule"))
        s.preview = ConfigPreview(["exp-title": "bold"])
        let read = s.read("title", as: .string, fallback: .string("x"))
        #expect(read.value == .string("b"))
        #expect(read.source == .experiment)
        #expect(read.arm == ConfigExperimentArm(experiment: "exp-title", variant: "bold", layer: "copy", propensity: 1))
        #expect(s.read("other", as: .string, fallback: .string("x")).value == .string("o"))
    }

    @Test func theForcedVariantIsExposedOnce() {
        let s = session()
        s.preview = ConfigPreview(["exp-title": "control"])
        _ = s.read("title", as: .string, fallback: .string("x"))
        s.expose("title")
        guard case let .exposed(exposure)? = s.takeRecords().first else {
            Issue.record("no experiment_exposed")
            return
        }
        #expect(exposure.arm.variant == "control")
    }

    @Test func anUnknownExperimentOrVariantChangesNothing() {
        let s = session()
        s.preview = ConfigPreview(["exp-title": "missing", "exp-other": "bold"])
        #expect(s.read("title", as: .string, fallback: .string("x")).value == .string("base"))
        s.preview = .none
        #expect(s.preview.isEmpty)
    }
}
