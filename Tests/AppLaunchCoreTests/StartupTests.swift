import AppLaunchCore
import Foundation
import Testing

private final class Records: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [StartupStageRecord] = []
    var all: [StartupStageRecord] { lock.withLock { stored } }
    func add(_ record: StartupStageRecord) { lock.withLock { stored.append(record) } }
}

@MainActor
@Suite("起動の段階と時間の上限")
struct StartupTests {
    @Test("段階を順に回し、上限を過ぎた段階は飛ばして先へ進む")
    func timeoutMovesOn() async {
        let records = Records()
        var order: [String] = []
        let startup = Startup([
            .stage("notifications", limit: .milliseconds(50)) {
                try await Task.sleep(for: .seconds(30))
                order.append("notifications")
            },
            .stage("catalog", limit: .seconds(5)) { order.append("catalog") },
        ], report: records.add)
        let result = await startup.run()
        #expect(result.map(\.stage) == ["notifications", "catalog"])
        #expect(result.map(\.result) == [.timeout, .ok])
        #expect(order == ["catalog"])
        #expect(records.all.map(\.stage) == ["notifications", "catalog"])
        #expect(startup.isFinished)
    }

    @Test("投げた段階は failed にして先へ進む")
    func failureMovesOn() async {
        struct Broken: Error {}
        let records = Records()
        let startup = Startup([
            .stage("config", limit: .seconds(5)) { throw Broken() },
            .stage("home", limit: .seconds(5)) {},
        ], report: records.add)
        #expect(await startup.run().map(\.result) == [.failed, .ok])
    }

    @Test("together の段階は同時に回し、遅い1つを待たずに他が終わる")
    func togetherRunsAtOnce() async {
        let records = Records()
        let clock = ContinuousClock()
        let started = clock.now
        let startup = Startup([
            .together([
                StartupStage("a", limit: .seconds(5)) { try await Task.sleep(for: .milliseconds(150)) },
                StartupStage("b", limit: .seconds(5)) { try await Task.sleep(for: .milliseconds(150)) },
                StartupStage("stuck", limit: .milliseconds(200)) { try await Task.sleep(for: .seconds(30)) },
            ]),
        ], report: records.add)
        let result = await startup.run()
        #expect(clock.now - started < .seconds(2))
        #expect(result.map(\.stage) == ["a", "b", "stuck"])
        #expect(result.map(\.result) == [.ok, .ok, .timeout])
        #expect(records.all.first?.stage != "stuck")
        #expect(startup.stageNames == ["a", "b", "stuck"])
    }
}
