#if canImport(UIKit)
import Foundation
import MetricKit
import Testing
@testable import SessionsCapture
@testable import SessionsCore
import SessionsTesting

final class FakeTree: MXCallStackTree {
    var body = Data()
    override func jsonRepresentation() -> Data { body }
}

final class FakeMetaData: MXMetaData {
    override var platformArchitecture: String { "arm64e" }
    override var regionFormat: String { "JP" }
    override var isTestFlightApp: Bool { false }
    override var lowPowerModeEnabled: Bool { false }
    override var pid: pid_t { 42 }
    override var applicationBuildVersion: String { "7" }
    override var osVersion: String { "iPhone OS 26.1 (23B85)" }
    override var deviceType: String { "iPhone17,1" }
}

final class FakeCrash: MXCrashDiagnostic {
    let tree = FakeTree()
    let facts = FakeMetaData()
    override var callStackTree: MXCallStackTree { tree }
    override var metaData: MXMetaData { facts }
    override var applicationVersion: String { "1.0.0" }
    override var exceptionType: NSNumber? { 1 }
    override var exceptionCode: NSNumber? { 0 }
    override var signal: NSNumber? { 10 }
    override var terminationReason: String? { "Namespace SIGNAL, Code 10 Bus error: 10" }
    override var exceptionReason: MXCrashDiagnosticObjectiveCExceptionReason? { nil }
}

final class FakePayload: MXDiagnosticPayload {
    let crash = FakeCrash()
    override var crashDiagnostics: [MXCrashDiagnostic]? { [crash] }
    override var hangDiagnostics: [MXHangDiagnostic]? { nil }
    override var cpuExceptionDiagnostics: [MXCPUExceptionDiagnostic]? { nil }
    override var appLaunchDiagnostics: [MXAppLaunchDiagnostic]? { nil }
    override var timeStampBegin: Date { Date(timeIntervalSince1970: 1_795_000_000) }
    override var timeStampEnd: Date { Date(timeIntervalSince1970: 1_795_000_060) }
}

func onSmallStack<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        let thread = Thread { continuation.resume(returning: autoreleasepool(invoking: work)) }
        thread.stackSize = 512 * 1024
        thread.start()
    }
}

func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "capture-\(UUID().uuidString)", directoryHint: .isDirectory)
}

func deepTree(frames: Int) -> Data {
    let frame = #"{"binaryUUID":"8EB0E923-65F8-3592-AC37-E01F0EDD73C8","binaryName":"A","address":4295000000,"subFrames":["#
    return Data((#"{"callStackPerThread":true,"callStacks":[{"threadAttributed":true,"callStackRootFrames":["#
        + String(repeating: frame, count: frames) + String(repeating: "]}", count: frames) + "]}]}").utf8)
}

struct MetricKitReportsTests {
    static func diagnostic(_ draft: SessionDiagnosticDraft) -> SessionDiagnostic {
        SessionDiagnostic(id: "dgn_aaaaaaaaaaaaaaaaaaaa", type: draft.type, installID: "install-0001", appVersion: draft.appVersion ?? "",
                          build: draft.build ?? "", osVersion: draft.osVersion ?? "", deviceModel: draft.deviceModel ?? "",
                          periodFrom: draft.periodFrom, periodTo: draft.periodTo, stack: draft.stack, meta: draft.meta)
    }

    @Test(arguments: [1000, 5000])
    func aDeepReportIsReceivedKeptReadBuiltAndFreedOnASmallStack(frames: Int) async throws {
        let folder = temporaryFolder()
        let body = await onSmallStack { () -> Data? in
            let payload = FakePayload()
            payload.crash.tree.body = deepTree(frames: frames)
            guard let draft = MetricKitReports.drafts(payload).first else { return nil }
            var made = Self.diagnostic(draft)
            (made.stack, made.stackTrim) = SessionRules.trimStack(made.stack, maxBytes: 2_000_000)
            let files = SessionDiagnosticFiles(directory: folder, maxFiles: 20)
            guard let kept = try? made.jsonData() else { return nil }
            files.add(kept, id: made.id, atMs: 1)
            guard let name = files.waiting().first, let read = files.read(name), read == made else { return nil }
            return try? read.jsonData()
        }
        let sent = try #require(body)
        #expect(sent.range(of: deepTree(frames: frames)) != nil)
        #expect(try SessionDiagnostic.decoded(from: sent).meta?["signal"] == .int(10))
    }

    @MainActor
    @Test(arguments: [(1000, SessionDiagnostic.StackTrim.none), (5000, .dropped)])
    func metricKitsReportGoesFromTheCaptureToTheSink(frames: Int, trim: SessionDiagnostic.StackTrim) async throws {
        let sink = RecordingDiagnosticSink()
        let folder = temporaryFolder()
        let sessions = AppSessions(sink: RecordingSessionSink(), deviceInfo: { .test() }, store: InMemorySessionStateStore(), ids: SequenceSessionIDs())
        let capture = SessionCapture(sessions: sessions, store: InMemorySessionStateStore(),
                                     diagnostics: SessionDiagnosticOutbox(sink: sink, directory: folder),
                                     launchGuard: SessionLaunchGuard(directory: folder, version: "1"))
        capture.start(watchHangs: false)
        defer { capture.stop() }
        let metrics = capture.metrics
        await onSmallStack {
            let payload = FakePayload()
            payload.crash.tree.body = deepTree(frames: frames)
            metrics.didReceive([payload])
        }
        for _ in 0..<1000 where await sink.diagnostics.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let sent = try #require(await sink.diagnostics.first)
        #expect(sent.type == .crash)
        #expect(sent.stackTrim == trim)
        #expect(sent.meta?["signal"] == .int(10))
        #expect(sent.meta?["terminationReason"] == .string("Namespace SIGNAL, Code 10 Bus error: 10"))
        #expect(sent.osVersion == "26.1")
    }
}
#endif
