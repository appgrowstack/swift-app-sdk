import Foundation

public enum AppGrowStackPlacementResult: String, Sendable, Hashable {
    case purchased
    case closed
    case skipped
}

public enum AppGrowStackFact: Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case date(Date)
}

public typealias AppGrowStackPlacementHandler = @MainActor @Sendable (
    _ placement: String, _ source: String?, _ facts: [String: AppGrowStackFact],
    _ completion: @escaping @MainActor @Sendable (AppGrowStackPlacementResult) -> Void
) -> Void

public final class AppGrowStackPlacementBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppGrowStackPlacementHandler?

    public init() {}

    var handler: AppGrowStackPlacementHandler? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

extension AppGrowStack {
    @MainActor public var placementHandler: AppGrowStackPlacementHandler? {
        get { placementBox.handler }
        set { placementBox.handler = newValue }
    }

    @MainActor public func register(placement: String, source: String? = nil, facts: [String: AppGrowStackFact] = [:],
                                    completion: @escaping @MainActor @Sendable (AppGrowStackPlacementResult) -> Void) {
        guard let handler = placementHandler else { return completion(.skipped) }
        handler(placement, source, facts, completion)
    }
}
