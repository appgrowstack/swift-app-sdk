import ConfigCore
import ConfigTesting
import ExperimentCore
import Foundation
import RulesCore
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func session(_ json: String, person: String = "p1", segments: Set<String> = [],
                     source: AssignmentSource = .appTransaction) -> ConfigSession {
    ConfigSession(set: Data(json.utf8), facts: ["platform": .string("ios")], person: person,
                  assignment: ConfigAssignment(id: person, source: source), internalDevice: false, segments: segments, now: now)
}

struct AssignmentAndSegmentTests {
    @Test func exposedCarriesTheAssignmentSourceAndTheSurface() {
        let json = #"""
        {"schema_version":1,"project":"p","version":3,"flags":{"paywall":{"type":"json","default":{"title":"x"}}},
         "experiments":[{"id":"exp-copy","layer":"paywall","variants":[
           {"name":"a","weight":1,"values":{"paywall":{"title":"x"}}},{"name":"b","weight":1,"values":{"paywall":{"title":"y"}}}],
           "starts_at":"2026-01-01T00:00:00Z","ends_at":null}]}
        """#
        let s = session(json, person: "install-1", source: .installID)
        _ = s.read("paywall", as: .json, fallback: .null)
        #expect(s.takeRecords().isEmpty)
        s.expose("paywall", surface: .screen)
        guard case let .exposed(exposure)? = s.takeRecords().first else {
            Issue.record("no experiment_exposed")
            return
        }
        #expect(exposure.assignmentSource == .installID)
        #expect(exposure.surface == .screen)
        #expect(ConfigEvent.exposed(exposure).parameters["surface"] == .string("screen"))
        #expect(ConfigEvent.exposed(exposure).parameters["assignment_source"] == .string("install_id"))
    }

    @Test func aWeeklyRotationShowsEveryoneTheSameVariantAndSwitchesItEachWeek() {
        let json = #"""
        {"schema_version":1,"project":"p","version":3,"flags":{"headline":{"type":"string","default":"x"}},
         "experiments":[{"id":"exp-weekly","layer":"paywall","rotation":"weekly","variants":[
           {"name":"a","weight":1,"values":{"headline":"a"}},{"name":"b","weight":1,"values":{"headline":"b"}}],
           "starts_at":"2027-01-01T00:00:00Z","ends_at":null}]}
        """#
        func read(_ person: String, at date: Date) -> JSONValue? {
            ConfigSession(set: Data(json.utf8), facts: [:], person: person, assignment: ConfigAssignment(id: person, source: .appTransaction),
                          internalDevice: false, segments: [], now: date).read("headline", as: .string, fallback: .null).value
        }
        let week = TimeInterval(7 * 24 * 60 * 60)
        for person in ["p1", "p2", "p3"] {
            #expect(read(person, at: now) == .string("a"))
            #expect(read(person, at: now.addingTimeInterval(week)) == .string("b"))
        }
        let unknown = json.replacingOccurrences(of: #""rotation":"weekly""#, with: #""rotation":"daily""#)
        let s = ConfigSession(set: Data(unknown.utf8), facts: [:], person: "p1", assignment: ConfigAssignment(id: "p1", source: .appTransaction),
                              internalDevice: false, segments: [], now: now)
        #expect(s.read("headline", as: .string, fallback: .null).value == .string("x"))
    }

    @Test func exposeBeforeAReadSendsNothing() {
        let json = #"{"schema_version":1,"project":"p","version":1,"flags":{"x":{"type":"bool","default":false}}}"#
        let s = session(json)
        s.expose("x")
        #expect(s.takeRecords().isEmpty)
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

    @Test func theIdPinnedByAnotherResolveInTheMeantimeIsUsed() async {
        let store = MemoryConfigAssignmentStore()
        let late = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: {
            store.pinnedInstallID = "i1"
            return "txn-1"
        })
        #expect(late == .install("i1"))
        #expect(store.appTransactionID == nil)
    }

    @Test func anInstallThatCouldNotReadTheAppStoreKeepsTheInstallID() async {
        let store = MemoryConfigAssignmentStore()
        let slow = await ConfigAssignment.resolve(installID: "i1", store: store, timeout: .milliseconds(10), appTransactionID: {
            try? await Task.sleep(for: .seconds(5))
            return "late"
        })
        #expect(slow == .install("i1"))
        #expect(store.pinnedInstallID == "i1")
        let next = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: { "txn-1" })
        #expect(next == .install("i1"))
        #expect(store.appTransactionID == nil)
        #expect(ConfigAssignment.stored(installID: "i2", store: store) == .install("i1"))
    }

    @Test func assignmentPrefersTheKeptIDThenTheAppStoreThenTheInstallID() async {
        let store = MemoryConfigAssignmentStore()
        #expect(ConfigAssignment.stored(installID: "i1", store: store) == .install("i1"))
        let read = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: { "txn-1" })
        #expect(read == ConfigAssignment(id: "txn-1", source: .appTransaction))
        #expect(store.appTransactionID == "txn-1")
        #expect(ConfigAssignment.stored(installID: "i1", store: store) == ConfigAssignment(id: "txn-1", source: .appTransaction))
        let kept = await ConfigAssignment.resolve(installID: "i1", store: store, appTransactionID: { "other" })
        #expect(kept.id == "txn-1")
    }
}
