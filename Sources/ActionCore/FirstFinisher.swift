@MainActor
final class FirstFinisher<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    private var cleanup: [Task<Void, Never>] = []

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func hold(_ task: Task<Void, Never>) {
        if continuation == nil { task.cancel() } else { cleanup.append(task) }
    }

    @discardableResult
    func finish(_ value: Value) -> Bool {
        guard let continuation else { return false }
        self.continuation = nil
        continuation.resume(returning: value)
        for task in cleanup { task.cancel() }
        cleanup = []
        return true
    }
}

@MainActor
func firstOf<Value: Sendable>(limit: Duration?, onTimeout timedOut: Value, _ work: @escaping @MainActor () async -> Value) async -> Value {
    guard let limit else { return await work() }
    return await withCheckedContinuation { continuation in
        let finisher = FirstFinisher(continuation)
        finisher.hold(Task { @MainActor in
            finisher.finish(await work())
        })
        finisher.hold(Task { @MainActor in
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            finisher.finish(timedOut)
        })
    }
}
