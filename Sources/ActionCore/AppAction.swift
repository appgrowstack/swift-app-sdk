import Foundation
import Observation

@MainActor
@Observable
public final class AppAction: Identifiable {
    public static let defaultTimeLimit: Duration = .seconds(30)

    public let id: ActionID
    public let timeLimit: Duration?
    public private(set) var isRunning = false
    public private(set) var lastResult: ActionResult?
    public private(set) var stoppedByReadiness = false

    @ObservationIgnored private let check: @MainActor () -> ActionReadiness
    @ObservationIgnored private let work: @MainActor () async throws -> ActionResult
    @ObservationIgnored private let reporter: ActionReporter

    public init(_ id: ActionID, reporter: ActionReporter, timeLimit: Duration? = AppAction.defaultTimeLimit,
                readiness: @escaping @MainActor () -> ActionReadiness = { .ready },
                perform: @escaping @MainActor () async throws -> ActionResult) {
        self.id = id
        self.reporter = reporter
        self.timeLimit = timeLimit
        self.check = readiness
        self.work = perform
    }

    public var readiness: ActionReadiness { check() }

    @discardableResult
    public func run() async -> ActionResult {
        let started = ContinuousClock.now
        guard !isRunning else {
            let result = ActionResult.blocked(.busy)
            report(result, since: started)
            return result
        }
        let result: ActionResult
        let stopped: Bool
        if case .blocked(let reason) = check() {
            result = .blocked(reason)
            stopped = true
        } else {
            stopped = false
            isRunning = true
            let work = self.work
            result = await firstOf(limit: timeLimit, onTimeout: .failed(.timeout)) { await Self.result(of: work) }
            isRunning = false
        }
        stoppedByReadiness = stopped
        lastResult = result
        report(result, since: started)
        return result
    }

    public func clearResult() {
        stoppedByReadiness = false
        lastResult = nil
    }

    private func report(_ result: ActionResult, since started: ContinuousClock.Instant) {
        reporter.report(ActionRecord(id: id, result: result, ms: Self.milliseconds(ContinuousClock.now - started)))
    }

    static func result(of work: @MainActor () async throws -> ActionResult) async -> ActionResult {
        do {
            return try await work()
        } catch let failure as ActionFailure {
            return .failed(failure.reason)
        } catch is CancellationError {
            return .blocked(.cancelled)
        } catch let error as URLError {
            return .failed(ActionFailure.reason(for: error))
        } catch {
            return .failed(.unknown)
        }
    }

    static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}

extension ActionFailure {
    public static func reason(for error: URLError) -> ActionReason {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed:
            .offline
        case .timedOut: .timeout
        case .cancelled: .cancelled
        case .userAuthenticationRequired: .notSignedIn
        default: .server
        }
    }
}
