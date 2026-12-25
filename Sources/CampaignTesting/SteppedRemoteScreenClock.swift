import CampaignCore
import os

public final class SteppedRemoteScreenClock: RemoteScreenClock {
    private struct Sleeper {
        let until: Int
        let wake: CheckedContinuation<Void, Never>
    }

    private struct State {
        var now = 0
        var next = 0
        var sleepers: [Int: Sleeper] = [:]
        var cancelled: Set<Int> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    public func nowMs() -> Int { state.withLock { $0.now } }

    public func advance(ms: Int) {
        let due = state.withLock { state in
            state.now += ms
            let now = state.now
            let due = state.sleepers.filter { $0.value.until <= now }
            due.keys.forEach { state.sleepers[$0] = nil }
            return due.values.map(\.wake)
        }
        due.forEach { $0.resume() }
    }

    public func sleep(ms: Int) async {
        let id = state.withLock { state in
            state.next += 1
            return state.next
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let passed = state.withLock { state in
                    guard ms > 0, state.cancelled.remove(id) == nil else { return true }
                    state.sleepers[id] = Sleeper(until: state.now + ms, wake: continuation)
                    return false
                }
                if passed { continuation.resume() }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                guard let sleeper = state.sleepers.removeValue(forKey: id) else {
                    state.cancelled.insert(id)
                    return nil as Sleeper?
                }
                return sleeper
            }
            sleeper?.wake.resume()
        }
    }
}
