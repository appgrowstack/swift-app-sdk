public enum ExperimentHash {
    public static let range: Double = 4_294_967_296

    public static func hash32(_ input: String) -> UInt32 {
        var hash: UInt32 = 0x811c9dc5
        for unit in input.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 0x01000193
        }
        hash ^= hash >> 16
        hash = hash &* 0x85ebca6b
        hash ^= hash >> 13
        hash = hash &* 0xc2b2ae35
        hash ^= hash >> 16
        return hash
    }

    public static func unit(_ input: String) -> Double {
        Double(hash32(input)) / range
    }

    public static func round6(_ value: Double) -> Double {
        (value * 1_000_000).rounded() / 1_000_000
    }
}

public enum ExperimentSide: String, Sendable, Hashable, CaseIterable {
    case treatment
    case holdout
}
