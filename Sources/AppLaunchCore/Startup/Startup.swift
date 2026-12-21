public enum StartupStageResult: String, Hashable, Sendable, CaseIterable {
    case ok
    case timeout
    case failed
}

public struct StartupStageRecord: Hashable, Sendable {
    public static let eventName = "startup_stage"

    public let stage: String
    public let ms: Int
    public let result: StartupStageResult

    public init(stage: String, ms: Int, result: StartupStageResult) {
        self.stage = stage
        self.ms = max(0, ms)
        self.result = result
    }
}

public struct StartupStage: Sendable {
    public let name: String
    public let limit: Duration
    let work: @MainActor @Sendable () async throws -> Void

    public init(_ name: String, limit: Duration, _ work: @escaping @MainActor @Sendable () async throws -> Void) {
        self.name = name
        self.limit = limit
        self.work = work
    }
}

public enum StartupStep: Sendable {
    case stage(StartupStage)
    case together([StartupStage])

    public static func stage(_ name: String, limit: Duration, _ work: @escaping @MainActor @Sendable () async throws -> Void) -> StartupStep {
        .stage(StartupStage(name, limit: limit, work))
    }

    var stages: [StartupStage] {
        switch self {
        case .stage(let stage): [stage]
        case .together(let stages): stages
        }
    }
}

@MainActor
public final class Startup {
    public let steps: [StartupStep]
    public private(set) var records: [StartupStageRecord] = []
    public private(set) var isFinished = false
    private let report: @Sendable (StartupStageRecord) -> Void

    public init(_ steps: [StartupStep], report: @escaping @Sendable (StartupStageRecord) -> Void) {
        self.steps = steps
        self.report = report
    }

    public var stageNames: [String] { steps.flatMap(\.stages).map(\.name) }

    @discardableResult
    public func run() async -> [StartupStageRecord] {
        for step in steps {
            let report = self.report
            let running = step.stages.map { stage in
                Task { @MainActor in
                    let record = await Self.run(stage)
                    report(record)
                    return record
                }
            }
            for task in running {
                records.append(await task.value)
            }
        }
        isFinished = true
        return records
    }

    static func run(_ stage: StartupStage) async -> StartupStageRecord {
        let started = ContinuousClock.now
        let work = stage.work
        let result = await firstOf(limit: stage.limit, onTimeout: StartupStageResult.timeout) {
            do {
                try await work()
                return .ok
            } catch {
                return .failed
            }
        }
        return StartupStageRecord(stage: stage.name, ms: milliseconds(ContinuousClock.now - started), result: result)
    }

    static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}

@MainActor
final class StartupFinisher<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    private var sleeper: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func sleep(_ task: Task<Void, Never>) {
        if continuation == nil { task.cancel() } else { sleeper = task }
    }

    func finish(_ value: Value) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: value)
        sleeper?.cancel()
        sleeper = nil
    }
}

@MainActor
func firstOf<Value: Sendable>(limit: Duration, onTimeout timedOut: Value, _ work: @escaping @MainActor () async -> Value) async -> Value {
    await withCheckedContinuation { continuation in
        let finisher = StartupFinisher(continuation)
        Task { @MainActor in finisher.finish(await work()) }
        finisher.sleep(Task { @MainActor in
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            finisher.finish(timedOut)
        })
    }
}
