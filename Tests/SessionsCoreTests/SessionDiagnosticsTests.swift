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

    let tree = Data(Self.treeJSON.utf8)

    func json(_ data: Data) throws -> NSDictionary { try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary) }

    @Test func theTreeGoesOutByteForByte() throws {
        let body = try diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa", stack: tree).jsonData()
        #expect(body.range(of: tree) != nil)
        #expect(try json(body)["stack"] as? NSDictionary == json(tree))
        #expect(try SessionDiagnostic.decoded(from: body).stack == tree)
    }

    @Test func aTreeTooBigKeepsTheAttributedThreadThenNothing() throws {
        let (same, none) = SessionRules.trimStack(tree, maxBytes: 100_000)
        #expect(none == .none)
        #expect(same == tree)

        let (main, attributed) = SessionRules.trimStack(tree, maxBytes: 2000)
        #expect(attributed == .attributedThread)
        let kept = try #require(try json(main)["callStacks"] as? [NSDictionary])
        #expect(kept == [try #require((json(tree)["callStacks"] as? [NSDictionary])?.first)])
        #expect(try json(main)["callStackPerThread"] as? Bool == true)

        let (empty, dropped) = SessionRules.trimStack(tree, maxBytes: 100)
        #expect(dropped == .dropped)
        #expect(empty == SessionDiagnostic.emptyStack)
    }

    @Test(arguments: ["", "{}", "[]", "null", #"{"callStacks":{}}"#, #"{"callStacks":[{"a":1]}"#, #"{"callStacks":[]"#, #"{"callStacks":[]} x"#, #"{"callStacks":["\"#])
    func aTreeThatIsMissingOrBrokenIsDropped(text: String) {
        let (stack, trim) = SessionRules.trimStack(Data(text.utf8), maxBytes: 1000)
        #expect(trim == .dropped)
        #expect(stack == SessionDiagnostic.emptyStack)
    }

    @Test func bracketsAndQuotesInsideANameDoNotEndTheTree() {
        let text = #" { "callStacks" : [ {"threadAttributed" : true, "n":"a\"]}\\"} , {"threadAttributed":false,"n":"\#(String(repeating: "x", count: 200))"} ] } "#
        #expect(SessionRules.trimStack(Data(text.utf8), maxBytes: 1000).1 == .none)
        let (kept, trim) = SessionRules.trimStack(Data(text.utf8), maxBytes: 100)
        #expect(trim == .attributedThread)
        #expect(String(decoding: kept, as: UTF8.self) == #"{"callStacks":[{"threadAttributed" : true, "n":"a\"]}\\"}]}"#)
    }

    @Test(arguments: [Data(), Data("{".utf8), Data(DiagnosticFilesTests.treeText(frames: 5000).utf8)])
    func aCrashWhoseTreeCannotGoStillSendsItsCause(stack: Data) async throws {
        var crash = diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa", stack: stack)
        crash.type = .crash
        crash.meta = SessionRules.crashMeta(exceptionType: 1, exceptionCode: 0, signal: 10, terminationReason: "Namespace SIGNAL",
                                            exceptionName: nil, exceptionClassName: nil)
        let sink = RecordingDiagnosticSink()
        let outbox = SessionDiagnosticOutbox(sink: sink, directory: directory(), clock: clock)
        await outbox.add(crash)
        await outbox.flush()
        let sent = try #require(await sink.diagnostics.first)
        #expect(sent.type == .crash)
        #expect(sent.meta == crash.meta)
        #expect(sent.stackTrim == .dropped)
        #expect(try json(sent.jsonData())["stack"] as? NSDictionary == ["callStacks": []])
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
        let back = try SessionDiagnostic.decoded(from: d.jsonData())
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
                                           stack: tree, meta: ["platformArchitecture": .string("arm64e")])
        let made = sessions.diagnostic(draft, id: "dgn_abcdefghijklmnopqrst", appBinary: "GohobiHabit")
        #expect(made.sessionID == "ses_test0000000000000001")
        #expect(made.hangT == 4000)
        #expect(made.appVersion == "1.8.0")
        #expect(made.build == "42")
        #expect(made.osVersion == "26.1")
        #expect(made.installID == "install-0001")
        #expect(made.appBinary == "GohobiHabit")

        let launch = sessions.diagnostic(SessionDiagnosticDraft(kind: .launch, periodFrom: 0, periodTo: 1, durationMs: 4000, build: "41", stack: Data()),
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

    func diagnostic(_ id: String, stack: Data = SessionDiagnostic.emptyStack) -> SessionDiagnostic {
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
        #expect(await outbox.waitingIDs() == ["dgn_aaaaaaaaaaaaaaaaaaaa", "dgn_bbbbbbbbbbbbbbbbbbbb"])

        await sink.setFailing(false)
        await sink.enqueue(.dropped)
        await outbox.flush()
        #expect(await sink.diagnostics.map(\.id) == ["dgn_aaaaaaaaaaaaaaaaaaaa", "dgn_bbbbbbbbbbbbbbbbbbbb"])
        #expect(await outbox.waitingIDs().isEmpty)
    }

    @Test func theOutboxMakesTheTreeFitKeepsTheNewestAndForgetsTheOld() async throws {
        let sink = RecordingDiagnosticSink()
        let outbox = SessionDiagnosticOutbox(sink: sink, directory: directory(), maxFiles: 2, maxAgeMs: 60_000, maxStackBytes: 2000, clock: clock)
        await outbox.add(diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa", stack: tree))

        for id in ["dgn_bbbbbbbbbbbbbbbbbbbb", "dgn_cccccccccccccccccccc"] {
            clock.advance(ms: 1)
            await outbox.add(diagnostic(id))
        }
        #expect(await outbox.waitingIDs() == ["dgn_bbbbbbbbbbbbbbbbbbbb", "dgn_cccccccccccccccccccc"])

        await outbox.add(diagnostic("dgn_dddddddddddddddddddd", stack: tree))
        let last = FileManager.default.enumerator(at: await outbox.directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .first { $0.lastPathComponent.contains("dddd") }
        #expect(try SessionDiagnostic.decoded(from: Data(contentsOf: #require(last))).stackTrim == .attributedThread)

        clock.advance(ms: 61_000)
        await outbox.flush()
        #expect(await sink.diagnostics.isEmpty)
        #expect(await outbox.waitingIDs().isEmpty)
    }

    @Test func theBodyIsTheSchemasShape() throws {
        let text = String(decoding: try diagnostic("dgn_aaaaaaaaaaaaaaaaaaaa").jsonData(), as: UTF8.self)
        #expect(text == #"{"app_version":"3.3.1","build":"331","device_model":"iPhone17,1","duration_ms":5200,"id":"dgn_aaaaaaaaaaaaaaaaaaaa","install_id":"install-0001","kind":"hang","os_version":"26.1","period_from":1,"period_to":2,"platform":"ios","sdk_version":"\#(SessionsSDK.version)","stack_trim":"none","stack":{"callStacks":[]}}"#)
        #expect(RandomSessionIDs.makeDiagnosticID().range(of: "^dgn_[A-Za-z0-9]{20}$", options: .regularExpression) != nil)
    }
}
