@MainActor
package enum BoundedWait {
    @discardableResult
    package static func finished(within limitMs: Int, clock: any RemoteScreenClock, _ work: @escaping @MainActor () async -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            let answer = SingleAnswer(continuation)
            let limit = Task { @MainActor in
                await clock.sleep(ms: limitMs)
                answer.give(false)
            }
            Task { @MainActor in
                await work()
                limit.cancel()
                answer.give(true)
            }
        }
    }
}

@MainActor
private final class SingleAnswer {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func give(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
