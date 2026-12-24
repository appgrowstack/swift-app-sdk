import Foundation

public final class AppGrowStackClock: @unchecked Sendable {
    private let device: @Sendable () -> Date
    private let lock = NSLock()
    private var storedOffset = 0

    public init(device: @escaping @Sendable () -> Date = { Date() }) {
        self.device = device
    }

    public var offset: Int {
        get { lock.withLock { storedOffset } }
        set { lock.withLock { storedOffset = newValue } }
    }

    public func now() -> Date {
        device().addingTimeInterval(TimeInterval(offset))
    }

    public func deviceNow() -> Date {
        device()
    }

    public var read: @Sendable () -> Date {
        { [self] in now() }
    }
}

extension AppGrowStack {
    public func forgetIdentity() {
        adopted.value = nil
        storage.personID = nil
        storage.firstSeenAt = nil
        me.forget([.price, .entitlement, .offerWindows])
    }
}
