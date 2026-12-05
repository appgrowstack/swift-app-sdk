import ConfigCore
import ConfigTesting
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func session(_ json: String, person: String = "p1", segments: Set<String> = [],
                     source: ConfigAssignment.Source = .appTransaction) -> ConfigSession {
    ConfigSession(set: Data(json.utf8), facts: ["platform": .string("ios")], person: person,
                  assignment: ConfigAssignment(id: person, source: source), internalDevice: false, segments: segments, now: now)
}

struct AssignmentAndSegmentTests {
    @Test func exposedCarriesTheAssignmentSource() {
        let json = #"""
        {"schema_version":1,"project":"p","version":3,"flags":{"paywall":{"type":"json","default":{"title":"x"},"experiment":{"id":"exp-copy","variants":[
           {"name":"a","weight":1,"value":{"title":"x"}},{"name":"b","weight":1,"value":{"title":"y"}}],
           "metric":{"event":"purchase_completed","within_hours":168},"starts_at":"2026-01-01T00:00:00Z","ends_at":null}}}}
        """#
        let s = session(json, person: "install-1", source: .installID)
        _ = s.read("paywall", as: .json, fallback: .null)
        guard case let .exposed(_, _, _, _, _, source)? = s.takeRecords().first else {
            Issue.record("no config_exposed")
            return
        }
        #expect(source == .installID)
        #expect(ConfigEvent.exposed(key: "k", experiment: "e", variant: "a", setVersion: 1, propensity: 1, assignmentSource: .appTransaction)
            .parameters["assignment_source"] == .string("app_transaction"))
    }

    @Test func segmentConditions() {
        let json = #"""
        {"schema_version":1,"project":"p","version":1,"flags":{"badge":{"type":"string","default":"none","rules":[
          {"when":{"segment":"interview_2026_12"},"value":"interview"},
          {"when":{"all":[{"fact":"platform","eq":"ios"},{"segment":"power_free","not":true}]},"value":"not_power"}
        ]}}}
        """#
        #expect(session(json, segments: ["interview_2026_12"]).read("badge", as: .string, fallback: .string("x")).value == .string("interview"))
        #expect(session(json, segments: []).read("badge", as: .string, fallback: .string("x")).value == .string("not_power"))
        #expect(session(json, segments: ["power_free"]).read("badge", as: .string, fallback: .string("x")).value == .string("none"))
        let bad = session(#"{"schema_version":1,"project":"p","version":1,"flags":{"x":{"type":"bool","default":false,"rules":[{"when":{"segment":"a","not":"yes"},"value":true}]}}}"#)
        #expect(bad.read("x", as: .bool, fallback: .bool(true)).source == .fallback)
    }

    @Test func assignmentPrefersTheKeptIDThenTheAppStoreThenTheInstallID() async {
        let store = MemoryConfigAssignmentStore()
        #expect(ConfigAssignment.stored(installID: "i1", store: store) == .install("i1"))
        let none = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: { nil })
        #expect(none == .install("i1"))
        let slow = await ConfigAssignment.resolve(installID: "i1", store: store, timeout: .milliseconds(10), appTransactionID: {
            try? await Task.sleep(for: .seconds(5))
            return "late"
        })
        #expect(slow == .install("i1"))
        let read = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: { "txn-1" })
        #expect(read == ConfigAssignment(id: "txn-1", source: .appTransaction))
        #expect(store.appTransactionID == "txn-1")
        #expect(ConfigAssignment.stored(installID: "i1", store: store) == ConfigAssignment(id: "txn-1", source: .appTransaction))
        let kept = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: { "other" })
        #expect(kept.id == "txn-1")
    }
}
