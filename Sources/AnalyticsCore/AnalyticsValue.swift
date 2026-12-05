public enum AnalyticsValue: Sendable, Equatable {

    case text(String)

    case count(Int)

    case number(Double)

    case flag(Bool)

    public static func bucket(_ value: Int, edges: [Int]) -> AnalyticsValue {
        let sorted = edges.sorted()
        guard let first = sorted.first, value >= first else {
            return .text(String(sorted.first.map { $0 - 1 } ?? 0))
        }
        for (index, lower) in sorted.enumerated() {
            let upper = index + 1 < sorted.count ? sorted[index + 1] : nil
            guard let upper else { return .text("\(lower)_plus") }
            if value < upper { return .text("\(lower)_\(upper - 1)") }
        }
        return .text("\(first)_plus")
    }

    public static func bucket(_ value: Int, edges: [Int], labels: [String]) -> AnalyticsValue {
        let sorted = edges.sorted()
        guard labels.count == sorted.count + 1 else { return bucket(value, edges: edges) }
        let band = sorted.lastIndex { value >= $0 }.map { $0 + 1 } ?? 0
        return .text(labels[band])
    }
}

extension AnalyticsValue: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .text(value): return value
        case let .count(value): return String(value)
        case let .number(value): return String(value)
        case let .flag(value): return value ? "true" : "false"
        }
    }
}
