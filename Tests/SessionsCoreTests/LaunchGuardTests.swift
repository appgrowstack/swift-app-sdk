import Foundation
import Testing
import SessionsCore

struct LaunchGuardTests {
    let base = FileManager.default.temporaryDirectory.appending(path: "launch-\(UUID().uuidString)", directoryHint: .isDirectory)

    func launch(_ version: String = "1.0.0 7 0.28.0") -> SessionLaunchGuard { SessionLaunchGuard(directory: base, version: version) }

    @Test func twoLaunchesInARowThatNeverSettleStopTheRestOfThatVersion() {
        #expect(launch().begin())
        #expect(launch().begin())
        #expect(!launch().begin())
        #expect(!launch().begin())
        #expect(launch("1.0.0 7 0.28.1").begin())
        #expect(launch("1.0.0 7 0.28.1").unfinishedLaunches == 1)
    }

    @Test func aLaunchThatSettlesStartsTheCountAgain() {
        #expect(launch().begin())
        #expect(launch().begin())
        launch().finish()
        #expect(launch().begin())
        #expect(launch().begin())
        #expect(!launch().begin())
    }

    @Test(arguments: ["", "x", "2", "-9\n1.0.0 7 0.28.0", "\n\n", "9999999999999999999999\n1.0.0 7 0.28.0"])
    func aBrokenMarkCountsAsNone(text: String) throws {
        try FileManager.default.createDirectory(at: launch().file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: launch().file)
        #expect(launch().begin())
        #expect(launch().unfinishedLaunches == 1)
    }

    @Test func aPlaceThatCannotBeWrittenDoesNotStopTheRecording() throws {
        try Data().write(to: base)
        #expect(launch().begin())
        #expect(launch().begin())
        #expect(launch().begin())
        launch().finish()
    }
}
