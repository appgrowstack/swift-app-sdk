import Foundation
import Testing
@testable import SessionsCore
import SessionsTesting

struct DiagnosticFilesTests {
    static func treeText(frames: Int) -> String {
        let frame = #"{"binaryUUID":"8EB0E923-65F8-3592-AC37-E01F0EDD73C8","binaryName":"A","address":4295000000,"subFrames":["#
        return #"{"callStackPerThread":true,"callStacks":[{"threadAttributed":true,"callStackRootFrames":["#
            + String(repeating: frame, count: frames) + String(repeating: "]}", count: frames) + "]}]}"
    }

    static func bodyText(id: String, stack: String) -> String {
        #"{"app_version":"3.3.1","build":"331","device_model":"iPhone17,1","id":"\#(id)","install_id":"install-0001","kind":"crash","meta":{"signal":10},"os_version":"26.1","period_from":1,"period_to":2,"platform":"ios","sdk_version":"0.27.1","stack":\#(stack),"stack_trim":"none"}"#
    }

    let clock = FakeSessionClock()
    let base = FileManager.default.temporaryDirectory.appending(path: "diagnostic-files-\(UUID().uuidString)", directoryHint: .isDirectory)
    var folder: URL { base.appending(path: "sessions/diagnostics", directoryHint: .isDirectory) }

    func keep(_ data: Data, name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: name))
    }

    @Test(arguments: [90, 1000, 5000])
    func aDeepReportKeptByAnOlderVersionIsStillSent(frames: Int) async throws {
        let id = "dgn_aaaaaaaaaaaaaaaaaaaa"
        try keep(Data(Self.bodyText(id: id, stack: Self.treeText(frames: frames)).utf8), name: "\(clock.nowMs())-\(id).json")
        let sink = RecordingDiagnosticSink()
        await SessionDiagnosticOutbox(sink: sink, directory: base, clock: clock).flush()
        #expect(await sink.diagnostics.map(\.id) == [id])
    }

    actor StuckSink: SessionDiagnosticSink {
        private(set) var received = 0

        func send(_ diagnostic: SessionDiagnostic) async throws -> SessionDiagnosticReply {
            received += 1
            try await Task.sleep(for: .seconds(600))
            return .stored
        }
    }

    func launchThatDiesWhileSending() async throws -> Int {
        let sink = StuckSink()
        let outbox = SessionDiagnosticOutbox(sink: sink, directory: base, clock: clock)
        let flush = Task { await outbox.flush() }
        for _ in 0..<200 where await sink.received == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let received = await sink.received
        let dead = FileManager.default.temporaryDirectory.appending(path: "dead-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: folder, to: dead)
        flush.cancel()
        await flush.value
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: dead, to: folder)
        return received
    }

    @Test func aReportThatWasBeingSentWhenTheAppDiedIsTriedOnceMoreThenDropped() async throws {
        let id = "dgn_aaaaaaaaaaaaaaaaaaaa"
        try keep(Data(Self.bodyText(id: id, stack: Self.treeText(frames: 3)).utf8), name: "\(clock.nowMs())-\(id).json")
        #expect(try await launchThatDiesWhileSending() == 1)
        #expect(try await launchThatDiesWhileSending() == 1)
        #expect(try await launchThatDiesWhileSending() == 0)
    }

    @Test func aReportThatWasBeingReadWhenTheAppDiedIsNeverReadAgain() async throws {
        let id = "dgn_aaaaaaaaaaaaaaaaaaaa"
        try keep(Data(Self.bodyText(id: id, stack: Self.treeText(frames: 3)).utf8), name: "\(clock.nowMs())-\(id).json.reading")
        let sink = RecordingDiagnosticSink()
        await SessionDiagnosticOutbox(sink: sink, directory: base, clock: clock).flush()
        #expect(await sink.diagnostics.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func theFileIsMarkedBeforeItIsReadAndGoesBackWhenItWasNotSent() throws {
        let files = SessionDiagnosticFiles(directory: folder, maxFiles: 20)
        let id = "dgn_aaaaaaaaaaaaaaaaaaaa"
        files.add(Data(Self.bodyText(id: id, stack: "{}").utf8), id: id, atMs: 5)
        let name = try #require(files.waiting().first)
        func onDisk() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        #expect(files.read(name)?.id == id)
        #expect(try onDisk() == [name + ".reading"])
        files.startSending(name)
        #expect(try onDisk() == [name + ".sending"])
        files.keepForLater(name)
        #expect(files.waiting() == [name])
        #expect(SessionDiagnosticFiles.id(name) == id)
    }

    @Test func brokenEmptyAndHugeFilesAreThrownAwayAndTheGoodOneIsSent() async throws {
        let good = "dgn_gggggggggggggggggggg"
        let whole = Self.bodyText(id: "dgn_bbbbbbbbbbbbbbbbbbbb", stack: Self.treeText(frames: 50))
        try keep(Data(), name: "\(clock.nowMs())-empty.json")
        try keep(Data(whole.utf8.prefix(whole.utf8.count / 2)), name: "\(clock.nowMs())-half.json")
        try keep(Data(repeating: 0, count: 4096), name: "\(clock.nowMs())-zeros.json")
        try keep(Data(#"{"stack":{},"id":7}"#.utf8), name: "\(clock.nowMs())-shape.json")
        try keep(Data(String(repeating: "[", count: 100_000).utf8), name: "\(clock.nowMs())-open.json")
        try keep(Data(Self.bodyText(id: "dgn_hhhhhhhhhhhhhhhhhhhh", stack: Self.treeText(frames: 50_000)).utf8), name: "\(clock.nowMs())-huge.json")
        try keep(Data(Self.bodyText(id: good, stack: Self.treeText(frames: 5)).utf8), name: "\(clock.nowMs() + 1)-\(good).json")
        let sink = RecordingDiagnosticSink()
        await SessionDiagnosticOutbox(sink: sink, directory: base, clock: clock).flush()
        #expect(await sink.diagnostics.map(\.id) == [good])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
