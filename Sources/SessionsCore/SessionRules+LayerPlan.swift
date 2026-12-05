import Foundation

package enum SessionLayerKind: Sendable, Equatable {
    case drawn
    case image
    case effect
    case glass
    case external
}

@MainActor
package protocol SessionLayerNode {
    var isShown: Bool { get }
    var kind: SessionLayerKind { get }
    var hasShadow: Bool { get }
    var clipsToBounds: Bool { get }
    var frameInRoot: SessionRect { get }
    var drawnInRoot: SessionRect { get }
    func forEachChild(_ body: (Self) -> Void)
}

package struct SessionLayerPlan<Node> {
    package var hide: [Node] = []
    package var unshadow: [Node] = []
    package var images: [Node] = []
    package var glass: [SessionRect] = []
    package var external = false
}

extension SessionRules {
    package static let layerPlanLimit = 10_000

    private enum Reach {
        case effect
        case unknown
        case area(SessionRect)
    }

    @MainActor
    package static func layerPlan<Node: SessionLayerNode>(root: Node, visible: SessionRect,
                                                          limit: Int = layerPlanLimit) -> SessionLayerPlan<Node>? {
        var plan = SessionLayerPlan<Node>()
        var visited = 0
        var unknown = false
        func walk(_ node: Node, clip: SessionRect) -> Reach {
            visited += 1
            guard visited <= limit else {
                unknown = true
                return .unknown
            }
            let kind = node.kind
            if kind == .effect || kind == .glass {
                plan.hide.append(node)
                if kind == .glass, let shown = node.frameInRoot.isFinite ? clip.intersection(node.frameInRoot) : nil {
                    plan.glass.append(shown)
                }
                return .effect
            }
            let frame = node.frameInRoot
            let drawn = node.drawnInRoot
            guard frame.isFinite, drawn.isFinite else { return .unknown }
            if kind == .external { plan.external = true }
            if kind == .image { plan.images.append(node) }
            if node.hasShadow { plan.unshadow.append(node) }
            let inner = node.clipsToBounds ? clip.intersection(frame) ?? .empty : clip
            var whole: SessionRect? = drawn
            node.forEachChild { child in
                guard child.isShown else { return }
                let marks = (plan.hide.count, plan.unshadow.count, plan.images.count, plan.external, plan.glass.count)
                switch walk(child, clip: inner) {
                case .effect:
                    return
                case .unknown:
                    whole = nil
                case .area(let reach):
                    whole = whole?.union(reach)
                    guard !reach.intersects(inner) else { return }
                    plan.hide.removeSubrange(marks.0...)
                    plan.unshadow.removeSubrange(marks.1...)
                    plan.images.removeSubrange(marks.2...)
                    plan.external = marks.3
                    plan.glass.removeSubrange(marks.4...)
                    plan.hide.append(child)
                }
            }
            if node.clipsToBounds { return .area(drawn) }
            return whole.map(Reach.area) ?? .unknown
        }
        _ = walk(root, clip: visible)
        return unknown ? nil : plan
    }
}

extension SessionRect {
    static let empty = SessionRect(x: 0, y: 0, w: 0, h: 0)

    func intersects(_ other: SessionRect) -> Bool {
        minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
    }
}
