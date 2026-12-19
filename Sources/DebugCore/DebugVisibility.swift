import AppEnvironment

public enum DebugBuildKind: String, Sendable, Hashable, Codable, CaseIterable {
    case development, test, store

    public init(_ reason: AppEnvironment.Reason) {
        switch reason {
        case .debugBuild, .simulator, .xcode, .developmentSigned, .debuggable: self = .development
        case .testFlight, .playTest: self = .test
        case .appStore, .playStore, .sideloaded: self = .store
        }
    }
}

public enum DebugItemGroup: String, Sendable, Hashable, Codable, CaseIterable {
    case read, override, development
}

public enum DebugOpening: String, Sendable, Hashable, Codable, CaseIterable {
    case shake, tap, link, launch
}

public struct DebugVisibility: Sendable, Hashable {
    public static let marks: Set<String> = ["internal_owner", "internal_tester"]

    public let build: DebugBuildKind
    public let groups: Set<DebugItemGroup>
    public let readsOverrides: Bool
    public let opens: Set<DebugOpening>

    public init(build: DebugBuildKind, groups: Set<DebugItemGroup>, readsOverrides: Bool, opens: Set<DebugOpening>) {
        self.build = build
        self.groups = groups
        self.readsOverrides = readsOverrides
        self.opens = opens
    }

    public static func resolve(reason: AppEnvironment.Reason, marks: Set<String>) -> DebugVisibility {
        let build = DebugBuildKind(reason)
        let marked = !marks.isDisjoint(with: Self.marks)
        switch build {
        case .development:
            return DebugVisibility(build: build, groups: Set(DebugItemGroup.allCases), readsOverrides: true, opens: Set(DebugOpening.allCases))
        case .test:
            return DebugVisibility(build: build, groups: marked ? [.read, .override] : [.read], readsOverrides: marked, opens: [.shake, .tap, .link])
        case .store:
            return DebugVisibility(build: build, groups: marked ? [.read] : [], readsOverrides: false, opens: marked ? [.tap, .link] : [])
        }
    }

    public static let closed = DebugVisibility(build: .store, groups: [], readsOverrides: false, opens: [])

    public func shows(_ group: DebugItemGroup) -> Bool {
        groups.contains(group)
    }

    public func opens(_ via: DebugOpening) -> Bool {
        opens.contains(via)
    }
}
