public enum LaunchSlot: Int, Hashable, Sendable, Comparable, CaseIterable {
    case onboarding
    case whatsNew
    case followUp
    case sheet

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public protocol LaunchItem: Hashable, Sendable {
    var slot: LaunchSlot { get }
}

public enum LaunchStep<Item: LaunchItem>: Hashable, Sendable {
    case present(Item)
    case busy(Item)
    case idle
}

public struct LaunchQueue<Item: LaunchItem>: Hashable, Sendable {

    public private(set) var waiting: [Item]
    public private(set) var presenting: Item?
    public private(set) var dropped: [Item] = []
    public private(set) var hasShownOnboarding = false
    public private(set) var hasShownPaywall = false
    public private(set) var hasShownFollowUp = false

    public init(_ items: [Item] = []) {
        waiting = []
        for item in items { add(item) }
    }

    public var next: LaunchStep<Item> {
        if let presenting { return .busy(presenting) }
        let ordered = waiting.enumerated().sorted { ($0.element.slot, $0.offset) < ($1.element.slot, $1.offset) }
        return ordered.first { isAllowed($0.element) }.map { .present($0.element) } ?? .idle
    }

    public var isIdle: Bool { next == .idle }

    public var held: [Item] {
        waiting.filter { !isAllowed($0) }
    }

    public mutating func add(_ item: Item) {
        guard item != presenting, !waiting.contains(item) else { return }
        waiting.append(item)
    }

    public mutating func withdraw(_ item: Item) {
        waiting.removeAll { $0 == item }
    }

    @discardableResult
    public mutating func presented(_ item: Item) -> [Item] {
        waiting.removeAll { $0 == item }
        presenting = item
        switch item.slot {
        case .onboarding:
            hasShownOnboarding = true
            let whatsNew = waiting.filter { $0.slot == .whatsNew }
            waiting.removeAll { $0.slot == .whatsNew }
            dropped += whatsNew
            return whatsNew
        case .followUp:
            hasShownFollowUp = true
            return []
        case .whatsNew, .sheet:
            return []
        }
    }

    public mutating func dismissed(_ item: Item, then followers: [Item] = []) {
        if presenting == item { presenting = nil }
        waiting.removeAll { $0 == item }
        for follower in followers { add(follower) }
    }

    public mutating func paywallShown() {
        hasShownPaywall = true
    }

    private func isAllowed(_ item: Item) -> Bool {
        switch item.slot {
        case .onboarding, .sheet:
            true
        case .whatsNew:
            !hasShownOnboarding && !hasShownPaywall
        case .followUp:
            !hasShownOnboarding && !hasShownPaywall && !hasShownFollowUp
        }
    }
}
