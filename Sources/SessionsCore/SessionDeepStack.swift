import Foundation

enum SessionDeepStack {
    static let stackBytes = 8 * 1024 * 1024

    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) throws -> T {
        let outcome = SessionDeepStackOutcome<T>()
        let thread = Thread { outcome.finish(Result(catching: work)) }
        thread.stackSize = stackBytes
        thread.start()
        return try outcome.wait().get()
    }
}

private final class SessionDeepStackOutcome<T: Sendable>: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<T, any Error>?

    func finish(_ result: Result<T, any Error>) {
        self.result = result
        done.signal()
    }

    func wait() -> Result<T, any Error> {
        done.wait()
        return result!
    }
}
