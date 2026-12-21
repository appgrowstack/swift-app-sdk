import ActionCore
import Foundation

public final class ActionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ActionRecord] = []

    public init() {}

    public var reporter: ActionReporter {
        ActionReporter { [self] record in lock.withLock { stored.append(record) } }
    }

    public var records: [ActionRecord] { lock.withLock { stored } }

    public func records(_ id: ActionID) -> [ActionRecord] { records.filter { $0.id == id } }

    public func last(_ id: ActionID) -> ActionRecord? { records(id).last }

    public func outcomes(_ id: ActionID) -> Set<ActionOutcome> { Set(records(id).map(\.outcome)) }

    public func clear() { lock.withLock { stored = [] } }
}
