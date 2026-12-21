import Foundation
import Testing
@testable import SessionsCore
import SessionsTesting

@MainActor
struct SessionDiagnosticsTests {
    let clock = FakeSessionClock()
    let store = InMemorySessionStateStore()

    static let treeJSON = """
    {"callStackPerThread":true,"callStacks":[
      {"threadAttributed":true,"callStackRootFrames":[{"binaryUUID":"70B89F27-1634-3580-A695-57CDB41D7743","offsetIntoBinaryTextSegment":123456,
        "sampleCount":1,"binaryName":"GohobiHabit","address":4295090000,"subFrames":[{"binaryUUID":"9AB3C1D2-0000-3000-8000-000000000001",
        "offsetIntoBinaryTextSegment":999,"binaryName":"SwiftUI","address":7000000999}]}]},
      {"threadAttributed":false,"callStackRootFrames":[{"binaryUUID":"9AB3C1D2-0000-3000-8000-000000000002","offsetIntoBinaryTextSegment":16,
        "binaryName":"libsystem_kernel.dylib","address":8000000016,"pad":"\(String(repeating: "x", count: 4000))"}]}
    ]}
    """

    func tree() throws -> SessionJSON { try JSONDecoder().decode(SessionJSON.self, from: Data(Self.treeJSON.utf8)) }

    @Test func theTreeGoesOutAsItCame() throws {
        let tree = try tree()
        #expect(tree["callStackPerThread"] == .bool(true))
        guard case .array(let stacks)? = tree["callStacks"], case .array(let roots)? = stacks.first?["callStackRootFrames"] else {
            Issue.record("no stacks"); return
        }
        #expect(roots.first?["address"] == .int(4_295_090_000))
        let again = try JSONDecoder().decode(SessionJSON.self, from: JSONEncoder().encode(tree))
        #expect(again == tree)
        let text = String(decoding: try JSONEncoder().encode(SessionJSON.object(["a": .int(4_295_090_000), "b": .double(1.5)])), as: UTF8.self)
        #expect(text.contains("4295090000"))
        #expect(!text.contains("4295090000."))
    }

    @Test func aTreeTooBigKeepsTheAttributedThreadThenNothing() throws {
        let tree = try tree()
        let (same, none) = SessionRules.trimStack(tree, maxBytes: 100_000)
        #expect(none == .none)
        #expect(same == tree)

        let (main, attributed) = SessionRules.trimStack(tree, maxBytes: 2000)
        #expect(attributed == .attributedThread)
        guard case .array(let kept)? = main["callStacks"] else { Issue.record("no stacks"); return }
        #expect(kept.count == 1)
        #expect(kept.first?["threadAttributed"] == .bool(true))

        let (empty, dropped) = SessionRules.trimStack(tree, maxBytes: 100)
        #expect(dropped == .dropped)
        #expect(empty["callStacks"] == .array([]))
        #expect(empty["callStackPerThread"] == .bool(true))
    }

    @Test func aCrashKeepsItsCauseWithoutTheMessage() {
        let meta = SessionRules.crashMeta(exceptionType: 1, exceptionCode: 0, signal: 11,
                                          terminationReason: "  Namespace SIGNAL, Code 11 Segmentation fault: 11 ",
                                          exceptionName: "NSInvalidArgumentException", exceptionClassName: "")
        #expect(meta == [
            "exceptionType": .int(1), "exceptionCode": .int(0), "signal": .int(11),
            "terminationReason": .string("Namespace SIGNAL, Code 11 Segmentation fault: 11"),
            "exceptionName": .string("NSInvalidArgumentException")
        ])
        let long = SessionRules.crashMeta(exceptionType: nil, exceptionCode: nil, signal: nil,
                                          terminationReason: String(repeating: "x", count: 500), exceptionName: nil, exceptionClassName: nil)
        #expect(long["terminationReason"] == .string(String(repeating: "x", count: SessionRules.crashMetaTextMax)))
        #expect(SessionDiagnosticType.crash.rawValue == "crash")
        #expect(SessionDiagnosticType.crash.kind == nil)
        #expect(SessionDiagnosticType.cpuException == SessionDiagnosticType(.cpuException))
    }

    @Test func aCrashGoesOutAsKindCrashAndComesBack() throws {
        var d = diagnostic("dgn_abcdefghijklmnopqrst")
        d.type = .crash
        let json = try JSONSerialization.jsonObject(with: d.jsonData()) as? [String: Any]
        #expect(json?["kind"] as? String == "crash")
        let back = try JSONDecoder().decode(SessionDiagnostic.self, from: d.jsonData())
        #expect(back.type == .crash)
        #expect(back == d)
        var hang = diagnostic("dgn_abcdefghijklmnopqrsu")
        hang.kind = .launch
        #expect(hang.type == .launch)
    }

    @Test func theOSVersionKeepsItsNumbers() {
        #expect(SessionRules.osVersionNumber("iPhone OS 26.1 (23B85)") == "26.1")
        #expect(SessionRules.osVersionNumber("26.0.1") == "26.0.1")
        #expect(SessionRules.osVersionNumber("beta") == "beta")
    }

    func hang(_ id: String, at: Int, ms: Int) -> SessionRecentHang {
        SessionRecentHang(sessionID: id, at: at, t: at - 1_000_000, ms: ms, appVersion: "3.3.1", build: "331")
    }

    @Test func aHangReportGoesToTheHangInItsPeriodWithTheNearestLength() {
        let hangs = [hang("ses_a", at: 1_000_000, ms: 5200), hang("ses_b", at: 1_400_000, ms: 3100), hang("ses_c", at: 90_000_000, ms: 5200)]
        #expect(SessionRules.matchHang(hangs, from: 900_000, to: 2_000_000, durationMs: 5000)?.sessionID == "ses_a")
        #expect(SessionRules.matchHang(hangs, from: 900_000, to: 2_000_000, durationMs: 3300)?.sessionID == "ses_b")
        #expect(SessionRules.matchHang(hangs, from: 0, to: 500_000, durationMs: 5200)?.sessionID == "ses_a")
        #expect(SessionRules.matchHang(hangs, from: 0, to: 100_000, durationMs: 5200) == nil)
        #expect(SessionRules.matchHang(hangs, from: 900_000, to: 2_000_000, durationMs: 400) == nil)
        let twice = [hang("ses_a", at: 1_000_000, ms: 5000), hang("ses_b", at: 1_100_000, ms: 5000)]
        #expect(SessionRules.matchHang(twice, from: 900_000, to: 2_000_000, durationMs: 5000)?.sessionID == "ses_b")
    }

    @Test func theRecorderKeepsItsLastHangsAndMatchesTheReportToTheSession() async throws {
        let sessions = AppSessions(sink: RecordingSessionSink(), deviceInfo: { .test() }, store: store, clock: clock, ids: SequenceSessionIDs())
        sessions.start()
        clock.advance(ms: 10_000)
        let startedAt = clock.nowMs() - 6000
        sessions.hang(startedAtMs: startedAt, ms: 5200)
        sessions.hang(startedAtMs: clock.nowMs(), ms: 500)
        await sessions.waitForSending()
        #expect(store.stored?.recentHangs == [SessionRecentHang(sessionID: "ses_test0000000000000001", at: startedAt, t: 4000, ms: 5200, appVersion: "1.8.0", build: "42")])

        let draft = SessionDiagnosticDraft(kind: .hang, periodFrom: startedAt - 60_000, periodTo: clock.nowMs(), durationMs: 5150,
                                           build: "41", osVersion: "iPhone OS 26.1 (23B85)", deviceModel: "iPhone17,1",
                                           stack: try tree(), meta: ["platformArchitecture": .string("arm64e")])
        let made = sessions.diagnostic(draft, id: "dgn_abcdefghijklmnopqrst", appBinary: "GohobiHabit")
        #expect(made.sessionID == "ses_test0000000000000001")
        #expect(made.hangT == 4000)
        #expect(made.appVersion == "1.8.0")
        #expect(made.build == "42")
        #expect(made.osVersion == "26.1")
        #expect(made.installID == "install-0001")
        #expect(made.appBinary == "GohobiHabit")

        let launch = sessions.diagnostic(SessionDiagnosticDraft(kind: .launch, periodFrom: 0, periodTo: 1, durationMs: 4000, build: "41", stack: .object([:])),
                                         id: "dgn_bcdefghijklmnopqrstu")
        #expect(launch.sessionID == nil)
        #expect(launch.hangT == nil)
        #expect(launch.build == "41")
    }

    @Test func onlyTheLastHangsAreKept() async {
        let sessions = AppSessions(sink: RecordingSessionSink(), deviceInfo: { .test() }, store: store, clock: clock, ids: SequenceSessionIDs())
        sessions.start()
        for i in 0..<(AppSessions.recentHangsKept + 5) {
            clock.advance(ms: 10_000)
            sessions.hang(startedAtMs: clock.nowMs() - 3000, ms: 2000 + i)
        }
        await sessions.waitForSending()
        #expect(store.stored?.recentHangs?.count == AppSessions.recentHangsKept)
        #expect(store.stored?.recentHangs?.first?.ms == 2005)
    }

    @Test func aStateKeptByAnOlderVersionHasNoHangs() throws {
        let old = #"{"hadSession":true,"running":false,"crashRecorded":false,"outbox":[]}"#
        let state = try JSONDecoder().decode(SessionStoredState.self, from: Data(old.utf8))
        #expect(state.recentHangs == nil)
    }

    func diagnostic(_ id: String, stack: SessionJSON = .object(["callStacks": .array([])])) -> SessionDiagnostic {
        SessionDiagnostic(id: id, kind: .hang, installID: "install-0001", appVersion: "3.3.1", build: "331", osVersion: "26.1",
                          deviceModel: "iPhone17,1", periodFrom: 1, periodTo: 2, durationMs: 5200, stack: stack)
    }

    func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "diagnostics-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test func theOutboxSendsOldestFirstAndKeepsWhatFailed() async throws {
        let sink = RecordingDiagnosticSink()
        let outbox = SessionDiagnosticOutbox(sink: sink, directory: directory(), clock: clock)
        await outbox.add(diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa"))
        clock.advance(ms: 1)
        await outbox.add(diagnostic("dgn_bbbbbbbbbbbbbbbbbbbb"))
        await sink.setFailing(true)
        await outbox.flush()
        #expect(await outbox.pending().map(\.id) == ["dgn_aaaaaaaaaaaaaaaaaaaa", "dgn_bbbbbbbbbbbbbbbbbbbb"])

        await sink.setFailing(false)
        await sink.enqueue(.dropped)
        await outbox.flush()
        #expect(await sink.diagnostics.map(\.id) == ["dgn_aaaaaaaaaaaaaaaaaaaa", "dgn_bbbbbbbbbbbbbbbbbbbb"])
        #expect(await outbox.pending().isEmpty)
    }

    @Test func theOutboxMakesTheTreeFitKeepsTheNewestAndForgetsTheOld() async throws {
        let sink = RecordingDiagnosticSink()
        let outbox = SessionDiagnosticOutbox(sink: sink, directory: directory(), maxFiles: 2, maxAgeMs: 60_000, maxStackBytes: 2000, clock: clock)
        await outbox.add(diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa", stack: try tree()))
        let kept = try #require(await outbox.pending().first)
        #expect(kept.stackTrim == .attributedThread)

        for id in ["dgn_bbbbbbbbbbbbbbbbbbbb", "dgn_cccccccccccccccccccc"] {
            clock.advance(ms: 1)
            await outbox.add(diagnostic(id))
        }
        #expect(await outbox.pending().map(\.id) == ["dgn_bbbbbbbbbbbbbbbbbbbb", "dgn_cccccccccccccccccccc"])

        clock.advance(ms: 61_000)
        await outbox.flush()
        #expect(await sink.diagnostics.isEmpty)
        #expect(await outbox.pending().isEmpty)
    }

    static func deepTree(frames: Int) -> SessionJSON {
        var frame = SessionJSON.object(["binaryName": .string("Trente-Deux"), "address": .int(4_295_000_000)])
        for depth in 0..<frames {
            frame = .object(["binaryUUID": .string("8EB0E923-65F8-3592-AC37-E01F0EDD73C8"), "offsetIntoBinaryTextSegment": .int(Int64(depth)),
                             "sampleCount": .int(1), "binaryName": .string("Trente-Deux"), "address": .int(4_295_000_000), "subFrames": .array([frame])])
        }
        return .object(["callStackPerThread": .bool(true),
                        "callStacks": .array([.object(["threadAttributed": .bool(true), "callStackRootFrames": .array([frame])])])])
    }

    @Test func aDeepStackIsKeptAndSentWithoutRunningOutOfTheThreadsStack() async throws {
        let sink = RecordingDiagnosticSink()
        let outbox = SessionDiagnosticOutbox(sink: sink, directory: directory(), clock: clock)
        let deep = Self.deepTree(frames: 220)
        await outbox.add(diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa", stack: deep))
        let kept = try #require(await outbox.pending().first)
        #expect(kept.stackTrim == .none)
        #expect(kept.stack == deep)
        await outbox.flush()
        #expect(await sink.diagnostics.map(\.stack) == [deep])
    }

    @Test func aDeepStackEncodesAndDecodesOffTheMainThread() async throws {
        let sent = diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa", stack: Self.deepTree(frames: 220))
        let back = try await Task.detached {
            try SessionDiagnostic.decoded(from: sent.jsonData())
        }.value
        #expect(back == sent)
        #expect(await Task.detached { sent.stack.byteCount }.value > 0)
    }

    @Test func theBodyIsTheSchemasShape() throws {
        let text = String(decoding: try diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa").jsonData(), as: UTF8.self)
        #expect(text == #"{"app_version":"3.3.1","build":"331","device_model":"iPhone17,1","duration_ms":5200,"id":"dgn_aaaaaaaaaaaaaaaaaaaa","install_id":"install-0001","kind":"hang","os_version":"26.1","period_from":1,"period_to":2,"platform":"ios","sdk_version":"\#(SessionsSDK.version)","stack":{"callStacks":[]},"stack_trim":"none"}"#)
        #expect(RandomSessionIDs.makeDiagnosticID().range(of: "^dgn_[A-Za-z0-9]{20}$", options: .regularExpression) != nil)
    }
}
