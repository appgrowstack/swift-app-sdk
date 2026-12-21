import ActionCore
import AnalyticsCore
import AppLaunchCore
import Foundation
import SetupAppGrowStack
import Testing

private final class TrackedEvents: AnalyticsClient, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [any AnalyticsEvent] = []
    var events: [any AnalyticsEvent] { lock.withLock { stored } }
    func track(_ event: any AnalyticsEvent) { lock.withLock { stored.append(event) } }
    func setUserProperty(_ property: any AnalyticsUserProperty) {}
}

@MainActor
@Suite("操作と起動の段階を計測に送る")
struct ActionAnalyticsTests {
    @Test("操作の結果は action_result で送る")
    func actionResult() async {
        let tracked = TrackedEvents()
        let action = AppAction("ai_weekly", reporter: .analytics(tracked), readiness: { .blocked(.noData) }) { .done }
        await action.run()
        let event = tracked.events.first
        #expect(event?.name == "action_result")
        #expect(event?.kind == .outcome)
        #expect(event?.parameters["action"] == .text("ai_weekly"))
        #expect(event?.parameters["result"] == .text("blocked"))
        #expect(event?.parameters["reason"] == .text("no_data"))
    }

    @Test("起動の段階は startup_stage で送る")
    func startupStage() async {
        let tracked = TrackedEvents()
        await Startup([.stage("catalog", limit: .seconds(5)) {}], analytics: tracked).run()
        let event = tracked.events.first
        #expect(event?.name == "startup_stage")
        #expect(event?.parameters["stage"] == .text("catalog"))
        #expect(event?.parameters["result"] == .text("ok"))
    }
}
