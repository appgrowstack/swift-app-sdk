import ActionCore
import ActionTesting
import Foundation
import Testing

@MainActor
private final class Practice {
    var practiced = false
    var calls = 0
}

@MainActor
@Suite("利用者の操作は必ず結果を1つ返す")
struct AppActionTests {
    @Test("できる時は実行し、done を1回送る")
    func doneIsReported() async {
        let recorder = ActionRecorder()
        var calls = 0
        let action = AppAction("ai_weekly", reporter: recorder.reporter) {
            calls += 1
            return .done
        }
        #expect(await action.run() == .done)
        #expect(calls == 1)
        #expect(action.lastResult == .done)
        #expect(recorder.records.count == 1)
        #expect(recorder.last("ai_weekly")?.outcome == .done)
        #expect(recorder.last("ai_weekly")?.reason == nil)
    }

    @Test("できない時は実行せず、理由付きの blocked を送る")
    func blockedSkipsTheWork() async {
        let recorder = ActionRecorder()
        let state = Practice()
        let action = AppAction("ai_weekly", reporter: recorder.reporter, readiness: { state.practiced ? .ready : .blocked(.noData) }) {
            state.calls += 1
            return .done
        }
        #expect(action.readiness == .blocked(.noData))
        #expect(await action.run() == .blocked(.noData))
        #expect(state.calls == 0)
        #expect(recorder.last("ai_weekly")?.result == .blocked(.noData))
        state.practiced = true
        #expect(action.readiness == .ready)
        #expect(await action.run() == .done)
        #expect(recorder.outcomes("ai_weekly") == [.blocked, .done])
    }

    @Test("投げたエラーは failed の理由になる")
    func thrownErrorsBecomeFailures() async {
        let recorder = ActionRecorder()
        let limit = AppAction("ask", reporter: recorder.reporter) { throw ActionFailure(.limit) }
        #expect(await limit.run() == .failed(.limit))
        let offline = AppAction("ask", reporter: recorder.reporter) { throw URLError(.notConnectedToInternet) }
        #expect(await offline.run() == .failed(.offline))
        struct Odd: Error {}
        let odd = AppAction("ask", reporter: recorder.reporter) { throw Odd() }
        #expect(await odd.run() == .failed(.unknown))
        #expect(recorder.records("ask").map(\.reason) == [.limit, .offline, .unknown])
    }

    @Test("時間の上限を過ぎたら timeout で失敗を返す")
    func timeLimitEndsTheWait() async {
        let recorder = ActionRecorder()
        let action = AppAction("slow", reporter: recorder.reporter, timeLimit: .milliseconds(50)) {
            try await Task.sleep(for: .seconds(30))
            return .done
        }
        #expect(await action.run() == .failed(.timeout))
        #expect(!action.isRunning)
        #expect(recorder.last("slow")?.result == .failed(.timeout))
    }

    @Test("実行中に重ねて押すと実行せず busy を返す")
    func secondTapWhileRunningIsBusy() async {
        let recorder = ActionRecorder()
        var calls = 0
        let gate = AsyncStream<Void>.makeStream()
        let action = AppAction("ai_weekly", reporter: recorder.reporter) {
            calls += 1
            for await _ in gate.stream { break }
            return .done
        }
        let first = Task { await action.run() }
        while !action.isRunning { await Task.yield() }
        #expect(await action.run() == .blocked(.busy))
        gate.continuation.yield()
        #expect(await first.value == .done)
        #expect(calls == 1)
        #expect(recorder.records("ai_weekly").map(\.outcome) == [.blocked, .done])
    }

    @Test("理由と id は決まった形にそろえる")
    func codesAreNormalized() {
        #expect(ActionReason("Not Enough Practice").rawValue == "not_enough_practice")
        #expect(ActionID("9lives").rawValue == "x9lives")
        #expect(ActionCode.isValid("ai_weekly"))
        #expect(!ActionCode.isValid("AI-weekly"))
        #expect(ActionReason.common.contains(.noData))
        #expect(!ActionReason("not_enough_practice").isCommon)
    }

    @Test("出来事の引数は action・result・reason・ms")
    func recordParameters() {
        let record = ActionRecord(id: "ai_weekly", result: .failed(.server), ms: 120)
        #expect(ActionRecord.eventName == "action_result")
        #expect(record.parameters == ["action": .text("ai_weekly"), "result": .text("failed"), "reason": .text("server"), "ms": .count(120)])
        #expect(ActionRecord(id: "x", result: .done, ms: -3).parameters["ms"] == .count(0))
    }
}
