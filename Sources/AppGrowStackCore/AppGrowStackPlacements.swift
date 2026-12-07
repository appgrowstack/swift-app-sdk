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

public struct AppGrowStackTap: Sendable, Hashable {
    public let sinceTapMs: Int
    public let factsMs: Int?

    public init(sinceTapMs: Int = 0, factsMs: Int? = nil) {
        self.sinceTapMs = max(0, sinceTapMs)
        self.factsMs = factsMs.map { max(0, $0) }
    }

    public init(tappedAt: ContinuousClock.Instant?, factsMs: Int?, now: ContinuousClock.Instant = .now) {
        let since = tappedAt.map { now - $0 } ?? .zero
        self.init(sinceTapMs: Int(since.components.seconds * 1000 + since.components.attoseconds / 1_000_000_000_000_000), factsMs: factsMs)
    }
}

public typealias AppGrowStackPlacementHandler = @MainActor @Sendable (
    _ placement: String, _ source: String?, _ facts: [String: AppGrowStackFact], _ tap: AppGrowStackTap,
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
                                    tappedAt: ContinuousClock.Instant? = nil, factsMs: Int? = nil,
                                    completion: @escaping @MainActor @Sendable (AppGrowStackPlacementResult) -> Void) {
        guard let handler = placementHandler else { return completion(.skipped) }
        handler(placement, source, facts, AppGrowStackTap(tappedAt: tappedAt, factsMs: factsMs), completion)
    }
}
