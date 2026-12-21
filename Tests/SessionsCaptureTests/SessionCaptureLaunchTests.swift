#if canImport(UIKit)
import Foundation
import Testing
import UIKit
@testable import SessionsCapture
import SessionsCore
import SessionsTesting

@MainActor
@Suite(.serialized)
struct SessionCaptureLaunchTests {
    let folder = temporaryFolder()
    let sink = RecordingDiagnosticSink()

    func capture(version: String = "1") -> SessionCapture {
        let store = FileSessionStateStore(directory: folder)
        let sessions = AppSessions(sink: RecordingSessionSink(), deviceInfo: { .test() }, store: store, ids: SequenceSessionIDs())
        return SessionCapture(sessions: sessions, store: store, diagnostics: SessionDiagnosticOutbox(sink: sink, directory: folder),
                              launchGuard: SessionLaunchGuard(directory: folder, version: version))
    }

    var mark: SessionLaunchGuard { SessionLaunchGuard(directory: folder, version: "1") }

    @Test func afterTwoLaunchesThatDiedTheCaptureStaysOffUntilAnotherVersion() async throws {
        for _ in 0..<SessionLaunchGuard.unfinishedLimit { #expect(mark.begin()) }
        let blocked = capture()
        blocked.start()
        #expect(blocked.isHeldBack)
        blocked.sessions.enterForeground()
        blocked.sessions.observe("screen_viewed", ["screen": .string("home")])
        #expect(blocked.sessions.currentSessionID == nil)
        blocked.startReplay(SessionReplayRecorder(sessions: blocked.sessions, sink: NoReplaySink(), store: SessionReplayStore(directory: folder)))
        #expect(blocked.replay == nil)
        blocked.stop()
        #expect(mark.unfinishedLaunches == SessionLaunchGuard.unfinishedLimit)

        let updated = capture(version: "2")
        updated.start()
        #expect(!updated.isHeldBack)
        updated.sessions.enterForeground()
        #expect(updated.sessions.currentSessionID != nil)
        updated.stop()
    }

    @Test func theMarkIsThereFromTheStartAndGoesAwayAfterAFewSeconds() async throws {
        let capture = capture()
        capture.start()
        #expect(mark.unfinishedLaunches == 1)
        try await Task.sleep(for: .milliseconds(SessionLaunchGuard.settleMs / 2))
        #expect(mark.unfinishedLaunches == 1)
        for _ in 0..<300 where mark.unfinishedLaunches > 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(mark.unfinishedLaunches == 0)
        capture.stop()
    }

    @Test func closingTheAppRightAwayIsNotCountedAsADeath() {
        let capture = capture()
        capture.start()
        NotificationCenter.default.post(name: UIApplication.willTerminateNotification, object: nil)
        #expect(mark.unfinishedLaunches == 0)
        capture.stop()
    }

    @Test func brokenAndEmptyFilesFromAnEarlierLaunchDoNotStopTheStart() async throws {
        let sessionsFolder = folder.appending(path: "sessions", directoryHint: .isDirectory)
        let diagnostics = sessionsFolder.appending(path: "diagnostics", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: diagnostics, withIntermediateDirectories: true)
        try Data().write(to: sessionsFolder.appending(path: "state.json"))
        try Data([0xFF, 0x00, 0x7B]).write(to: sessionsFolder.appending(path: "launch"))
        let now = SystemSessionClock().nowMs()
        try Data().write(to: diagnostics.appending(path: "\(now)-empty.json"))
        try Data(deepTree(frames: 1000).prefix(5000)).write(to: diagnostics.appending(path: "\(now)-half.json"))
        try deepTree(frames: 5000).write(to: diagnostics.appending(path: "\(now)-deep.json.reading"))
        let capture = capture()
        capture.start()
        capture.sessions.enterForeground()
        #expect(capture.sessions.currentSessionID != nil)
        for _ in 0..<1000 where try !FileManager.default.contentsOfDirectory(atPath: diagnostics.path).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: diagnostics.path).isEmpty)
        #expect(await sink.diagnostics.isEmpty)
        capture.stop()
    }
}

struct NoReplaySink: SessionReplaySink {
    func upload(_ segment: SessionReplayUpload) async throws -> SessionReplayUploadReply { .stored }
}
#endif
