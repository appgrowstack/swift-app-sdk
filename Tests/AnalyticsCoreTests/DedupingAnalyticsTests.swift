import Foundation
import Testing
@testable import AnalyticsCore
import AnalyticsTesting

@Suite("数え方の実施")
struct DedupingAnalyticsTests {

    private func makeDefaults() -> UserDefaults {
        let suite = "swift-analytics.tests.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)!
    }

    @Test("always は毎回通す")
    func passesAlways() {
        let recorder = RecordingAnalytics()
        let analytics = DedupingAnalytics(recorder, defaults: makeDefaults())

        analytics.track(TestEvent(name: "tapped", dedup: .always))
        analytics.track(TestEvent(name: "tapped", dedup: .always))

        #expect(recorder.count(of: "tapped") == 2)
    }

    @Test("session は起動中に 1 回だけ通す")
    func collapsesWithinSession() {
        let recorder = RecordingAnalytics()
        let analytics = DedupingAnalytics(recorder, defaults: makeDefaults())

        analytics.track(TestEvent(name: "paywall_seen", dedup: .session))
        analytics.track(TestEvent(name: "paywall_seen", dedup: .session))

        #expect(recorder.count(of: "paywall_seen") == 1)
    }

    @Test("install は起動をまたいで 1 回だけ通す")
    func collapsesAcrossLaunches() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()

        DedupingAnalytics(recorder, defaults: defaults)
            .track(TestEvent(name: "first_record", dedup: .install))
        DedupingAnalytics(recorder, defaults: defaults)
            .track(TestEvent(name: "first_record", dedup: .install))

        #expect(recorder.count(of: "first_record") == 1)
    }

    @Test("同じ出来事なら、パラメータが違っても install は 1 回")
    func installIgnoresParameters() {
        let recorder = RecordingAnalytics()
        let analytics = DedupingAnalytics(recorder, defaults: makeDefaults())

        analytics.track(TestEvent(name: "first_alert", dedup: .install, parameters: ["stage": .text("low")]))
        analytics.track(TestEvent(name: "first_alert", dedup: .install, parameters: ["stage": .text("soon")]))

        #expect(recorder.count(of: "first_alert") == 1)
    }

    @Test("always 以外は、宣言した期間が実際に repeat を落とす", arguments: DedupScope.allCases)
    func everyScopeNarrowsWhatItClaims(scope: DedupScope) {
        let recorder = RecordingAnalytics()
        let analytics = DedupingAnalytics(recorder, defaults: makeDefaults())

        analytics.track(TestEvent(name: "occurrence", dedup: scope))
        analytics.track(TestEvent(name: "occurrence", dedup: scope))

        #expect(recorder.count(of: "occurrence") == (scope == .always ? 2 : 1))
    }

    @Test("属性は間引かない")
    func neverCollapsesProperties() {
        let recorder = RecordingAnalytics()
        let analytics = DedupingAnalytics(recorder, defaults: makeDefaults())

        analytics.setUserProperty(TestProperty(name: "plan", value: "free"))
        analytics.setUserProperty(TestProperty(name: "plan", value: "free"))

        #expect(recorder.propertyLines == ["plan=free", "plan=free"])
    }

    @Test("型が書いた dedupKey が、any AnalyticsEvent 越しにも有効になる")
    func honoursDedupKeyWrittenOnTheType() {
        let recorder = RecordingAnalytics()
        let analytics = DedupingAnalytics(recorder, defaults: makeDefaults())

        analytics.track(StagedEvent(stage: "goal"))
        analytics.track(StagedEvent(stage: "goal"))
        analytics.track(StagedEvent(stage: "time"))

        #expect(recorder.count(of: "ob_step_viewed") == 2)
        let erased: any AnalyticsEvent = StagedEvent(stage: "goal")
        #expect(erased.dedupKey == "ob_step_viewed.goal")
    }
}

private struct StagedEvent: AnalyticsEvent {
    let stage: String
    var name: String { "ob_step_viewed" }
    var parameters: [String: AnalyticsValue] { ["stage": .text(stage)] }
    var kind: EventKind { .screen }
    var dedup: DedupScope { .install }
    var dedupKey: String { "\(name).\(stage)" }
}

private struct TestEvent: AnalyticsEvent {
    let name: String
    let dedup: DedupScope
    var parameters: [String: AnalyticsValue] = [:]
    var kind: EventKind { .interaction }
}

private struct TestProperty: AnalyticsUserProperty {
    let name: String
    let value: String
}
