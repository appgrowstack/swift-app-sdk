import Foundation

@MainActor
public final class CampaignFacts {
    private var local: [String: @MainActor () -> RemoteScreenFact?] = [:]
    private var reads: [String: @Sendable () async -> RemoteScreenFact?] = [:]
    private var kept: [String: RemoteScreenFact] = [:]
    private var started = 0
    private var keptFrom: [String: Int] = [:]
    private var startedForThePersonBefore = 0
    var onChange: (@MainActor () async -> Void)?

    public init() {}

    public func provide(_ name: String, _ read: @escaping @MainActor () -> RemoteScreenFact?) {
        reads[name] = nil
        kept[name] = nil
        local[name] = read
    }

    public func provide(_ name: String, cached read: @escaping @Sendable () async -> RemoteScreenFact?) {
        local[name] = nil
        reads[name] = read
    }

    public func invalidate(_ names: [String]) async {
        await reload(names.filter { reads[$0] != nil })
        await onChange?()
    }

    public func reload() async {
        await reload(Array(reads.keys))
    }

    static let nextPersonWaitMs = 3000

    var hasReads: Bool { !reads.isEmpty }

    func forgetThePersonBefore() {
        startedForThePersonBefore = started
        kept = [:]
    }

    func reloadForTheNextPerson(clock: any RemoteScreenClock) async {
        await BoundedWait.finished(within: Self.nextPersonWaitMs, clock: clock) { await self.reload() }
    }

    public var values: [String: RemoteScreenFact] {
        var out = kept
        for (name, read) in local { out[name] = read() }
        return out
    }

    private func reload(_ names: [String]) async {
        for name in names {
            guard let read = reads[name] else { continue }
            started += 1
            let turn = started
            let value = await read()
            guard reads[name] != nil, turn > max(startedForThePersonBefore, keptFrom[name, default: 0]) else { continue }
            keptFrom[name] = turn
            kept[name] = value
        }
    }
}
