public enum RemoteScreenSpareSlot: CaseIterable, Hashable, Sendable {
    case presented
    case inline

    public init(_ kind: RemoteScreenKind) {
        self = kind.isInline ? .inline : .presented
    }
}

public struct RemoteScreenSpares<Spare> {
    private var spares: [RemoteScreenSpareSlot: Spare] = [:]

    public init() {}

    public func has(_ slot: RemoteScreenSpareSlot) -> Bool { spares[slot] != nil }

    public mutating func warm(_ slot: RemoteScreenSpareSlot, make: () -> Spare) {
        guard spares[slot] == nil else { return }
        spares[slot] = make()
    }

    public mutating func take(_ slot: RemoteScreenSpareSlot) -> Spare? {
        spares.removeValue(forKey: slot)
    }
}
