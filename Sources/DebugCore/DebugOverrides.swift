import Foundation

public struct DebugEntitlementOverride: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case premium, free, expired
    }

    public let kind: Kind
    public let productID: String?

    public init(kind: Kind, productID: String? = nil) {
        self.kind = kind
        self.productID = kind == .free ? nil : productID
    }

    public static let premium = DebugEntitlementOverride(kind: .premium)
    public static let free = DebugEntitlementOverride(kind: .free)
    public static let expired = DebugEntitlementOverride(kind: .expired)
}

public enum DebugSource: Sendable, Hashable, Codable {
    case staging
    case local(URL)

    public var name: String {
        switch self {
        case .staging: "staging"
        case .local: "local"
        }
    }
}

public enum DebugOverrideKind: String, Sendable, Hashable, Codable, CaseIterable {
    case entitlement, purchase, clock, experiment, source
}

public struct DebugOverrides: Sendable, Hashable, Codable {
    public var entitlement: DebugEntitlementOverride?
    public var purchaseSimulation: Bool
    public var clockOffset: Int
    public var experiments: [String: String]
    public var source: DebugSource?

    public init(entitlement: DebugEntitlementOverride? = nil, purchaseSimulation: Bool = false, clockOffset: Int = 0,
                experiments: [String: String] = [:], source: DebugSource? = nil) {
        self.entitlement = entitlement
        self.purchaseSimulation = purchaseSimulation
        self.clockOffset = clockOffset
        self.experiments = experiments
        self.source = source
    }

    public static let none = DebugOverrides()

    public var kinds: [DebugOverrideKind] {
        var out: [DebugOverrideKind] = []
        if entitlement != nil { out.append(.entitlement) }
        if purchaseSimulation { out.append(.purchase) }
        if clockOffset != 0 { out.append(.clock) }
        if !experiments.isEmpty { out.append(.experiment) }
        if source != nil { out.append(.source) }
        return out
    }

    public var isEmpty: Bool { kinds.isEmpty }
}

public protocol DebugOverrideStore: Sendable {
    var overrides: DebugOverrides { get nonmutating set }
}

public struct UserDefaultsDebugOverrideStore: DebugOverrideStore, @unchecked Sendable {
    public static let key = "debug.overrides"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var overrides: DebugOverrides {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(DebugOverrides.self, from: $0) } ?? .none }
        nonmutating set { defaults.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }
}

public final class MemoryDebugOverrideStore: DebugOverrideStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: DebugOverrides

    public init(_ overrides: DebugOverrides = .none) {
        stored = overrides
    }

    public var overrides: DebugOverrides {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

public struct DebugEnvelope: Sendable, Hashable {
    public let kinds: [DebugOverrideKind]
    public let clockOffset: Int?

    public init(kinds: [DebugOverrideKind], clockOffset: Int?) {
        self.kinds = kinds
        self.clockOffset = clockOffset
    }
}

public final class DebugOverridesState: @unchecked Sendable {
    private let lock = NSLock()
    private let store: any DebugOverrideStore
    private var storedVisibility: DebugVisibility
    private var isolated = false

    public init(store: any DebugOverrideStore, visibility: DebugVisibility) {
        self.store = store
        storedVisibility = visibility
    }

    public var visibility: DebugVisibility {
        get { lock.withLock { storedVisibility } }
        set { lock.withLock { storedVisibility = newValue } }
    }

    public var saved: DebugOverrides {
        get { store.overrides }
        set { store.overrides = newValue }
    }

    public var effective: DebugOverrides {
        visibility.readsOverrides ? store.overrides : .none
    }

    public var envelope: DebugEnvelope? {
        let effective = effective
        guard !effective.isEmpty else { return nil }
        return DebugEnvelope(kinds: effective.kinds, clockOffset: effective.clockOffset == 0 ? nil : effective.clockOffset)
    }

    public var isIsolated: Bool {
        get { lock.withLock { isolated } }
        set { lock.withLock { isolated = newValue } }
    }
}
