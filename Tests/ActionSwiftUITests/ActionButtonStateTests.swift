import ActionCore
import ActionSwiftUI
import ActionTesting
import SwiftUI
import Testing

@MainActor
@Suite("ボタンが出す理由")
struct ActionButtonStateTests {
    @Test("blocked なら今の理由を出す")
    func blockedShowsReason() {
        let state = ActionButtonState(readiness: .blocked(.noData), isRunning: false, lastResult: nil)
        #expect(state.isBlocked)
        #expect(state.shownReason == .noData)
    }

    @Test("failed の後は理由を出し、実行中は出さない")
    func failedShowsReasonUntilRunning() {
        #expect(ActionButtonState(readiness: .ready, isRunning: false, lastResult: .failed(.offline)).shownReason == .offline)
        #expect(ActionButtonState(readiness: .ready, isRunning: true, lastResult: .failed(.offline)).shownReason == nil)
        #expect(ActionButtonState(readiness: .ready, isRunning: false, lastResult: .done).shownReason == nil)
    }

    @Test("操作から状態を読む")
    func readsTheAction() async {
        let recorder = ActionRecorder()
        let action = AppAction("ai_weekly", reporter: recorder.reporter) { .failed(.server) }
        _ = ActionButton(action, message: { $0.rawValue }) { _ in Text("Write") }
        await action.run()
        #expect(ActionButtonState(action).shownReason == .server)
        action.clearResult()
        #expect(ActionButtonState(action).shownReason == nil)
    }
}
