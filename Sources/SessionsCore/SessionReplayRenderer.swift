import Foundation

public enum SessionReplayRenderer: Sendable, Equatable {
    case hierarchy
    case layer
}

public struct SessionReplayRendererChoice: Sendable, Equatable {
    public enum Plan: Sendable, Equatable {
        case one(SessionReplayRenderer)
        case both
    }

    public static let samples = 9
    public static let fasterBy = 0.8
    public static let differingPixelShare = 0.001
    public static let differingStep = 32

    private var verified: [String: Bool] = [:]
    private var hierarchyMs: [Double] = []
    private var layerMs: [Double] = []

    public init() {}

    public func plan(screen: String?) -> Plan {
        guard let screen else { return .one(.hierarchy) }
        guard let same = verified[screen] else { return .both }
        return .one(same && layerIsFaster ? .layer : .hierarchy)
    }

    public mutating func compared(screen: String?, same: Bool, hierarchyMs: Double, layerMs: Double) {
        guard let screen else { return }
        verified[screen] = same
        Self.keep(&self.hierarchyMs, hierarchyMs)
        Self.keep(&self.layerMs, layerMs)
    }

    public mutating func spent(_ renderer: SessionReplayRenderer, ms: Double) {
        switch renderer {
        case .hierarchy: Self.keep(&hierarchyMs, ms)
        case .layer: Self.keep(&layerMs, ms)
        }
    }

    public var layerIsFaster: Bool {
        guard let layer = Self.median(layerMs), let hierarchy = Self.median(hierarchyMs) else { return false }
        return layer < hierarchy * Self.fasterBy
    }

    public static func sameRender(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        var differing = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > differingStep { differing += 1 }
        return Double(differing) <= Double(a.count) * differingPixelShare
    }

    private static func keep(_ list: inout [Double], _ ms: Double) {
        guard ms.isFinite, ms >= 0 else { return }
        list.append(ms)
        if list.count > samples { list.removeFirst(list.count - samples) }
    }

    private static func median(_ list: [Double]) -> Double? {
        list.isEmpty ? nil : list.sorted()[list.count / 2]
    }
}
