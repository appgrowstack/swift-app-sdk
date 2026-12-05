import Foundation

package struct SessionPoint: Sendable, Hashable {
    package var x: Double
    package var y: Double

    package init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

extension SessionRect {
    package var minX: Double { x }
    package var minY: Double { y }
    package var maxX: Double { x + w }
    package var maxY: Double { y + h }
    package var mid: SessionPoint { SessionPoint(x: x + w / 2, y: y + h / 2) }
    package var isFinite: Bool { x.isFinite && y.isFinite && w.isFinite && h.isFinite }

    package func contains(_ point: SessionPoint) -> Bool {
        point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }

    package func contains(_ other: SessionRect) -> Bool {
        other.minX >= minX && other.maxX <= maxX && other.minY >= minY && other.maxY <= maxY
    }

    package func union(_ other: SessionRect) -> SessionRect {
        let left = min(minX, other.minX), top = min(minY, other.minY)
        return SessionRect(x: left, y: top, w: max(maxX, other.maxX) - left, h: max(maxY, other.maxY) - top)
    }

    package func intersection(_ other: SessionRect) -> SessionRect? {
        let left = max(minX, other.minX), top = max(minY, other.minY)
        let right = min(maxX, other.maxX), bottom = min(maxY, other.maxY)
        guard right > left, bottom > top else { return nil }
        return SessionRect(x: left, y: top, w: right - left, h: bottom - top)
    }

    package func offsetBy(dx: Double, dy: Double) -> SessionRect {
        SessionRect(x: x + dx, y: y + dy, w: w, h: h)
    }

    package func insetBy(_ d: Double) -> SessionRect {
        SessionRect(x: x + d, y: y + d, w: w - 2 * d, h: h - 2 * d)
    }
}

package struct SessionHost: Sendable, Equatable {
    package var frame: SessionRect
    package var depth: Int
    package var inLineWithTouch: Bool

    package init(frame: SessionRect, depth: Int, inLineWithTouch: Bool) {
        self.frame = frame
        self.depth = depth
        self.inLineWithTouch = inLineWithTouch
    }
}

package enum SessionFrontStep<Node> {
    case one(Node?)
    case children([(node: Node, frame: SessionRect)])
}

@MainActor
package protocol SessionFrontNode {
    var presentedInFront: Self? { get }
    var frontStep: SessionFrontStep<Self> { get }
}

extension SessionRules {
    package static let markMoveMs = 500.0

    package static func touchReachesMark(frame: SessionRect, touchHit: Bool, hosts: [SessionHost]) -> Bool {
        guard touchHit else { return true }
        var holding = hosts.filter { $0.frame.insetBy(-1).contains(frame) }
        if holding.isEmpty { holding = hosts.filter { $0.frame.contains(frame.mid) } }
        guard let host = holding.max(by: { $0.depth < $1.depth }) else { return true }
        return host.inLineWithTouch
    }

    @MainActor
    package static func frontScreen<Node: SessionFrontNode>(root: Node?, near point: SessionPoint?) -> (screen: Node?, presented: Node?) {
        guard var node = root else { return (nil, nil) }
        var presented: Node?
        var hops = 0
        while let next = node.presentedInFront, hops < 32 {
            node = next
            presented = next
            hops += 1
        }
        for _ in 0..<32 {
            let next: Node?
            switch node.frontStep {
            case .one(let child):
                next = child
            case .children(let shown):
                if shown.count == 1 {
                    next = shown[0].node
                } else if let point {
                    next = shown.last { $0.frame.contains(point) }?.node
                } else {
                    next = nil
                }
            }
            guard let next else { break }
            node = next
        }
        return (node, presented)
    }
}

@MainActor
package final class SessionMarkBook<Screen: AnyObject, Window: AnyObject> {
    package enum Kind: Equatable, Sendable {
        case target(String)
        case layer
        case mask
        case noCapture
    }

    package final class Mark {
        package var kind: Kind
        package var layers: [String]
        package var frame: SessionRect?
        package var previousFrame: SessionRect?
        package var movedAtMs: Double = 0
        package var shown = false
        package var placed = false
        package weak var window: Window?
        package weak var screen: Screen?
        package weak var presented: Screen?
        package var screenOrigin: SessionPoint?

        init(kind: Kind, layers: [String]) {
            self.kind = kind
            self.layers = layers
        }
    }

    package private(set) var marks: [Int: Mark] = [:]

    package init() {}

    package func update(_ id: Int, kind: Kind, layers: [String]) {
        let mark = marks[id] ?? Mark(kind: kind, layers: layers)
        mark.kind = kind
        mark.layers = layers
        marks[id] = mark
    }

    package func moved(_ id: Int, kind: Kind, layers: [String], frame: SessionRect, nowMs: Double,
                       origin: (Screen, Window) -> SessionPoint?) -> Bool {
        update(id, kind: kind, layers: layers)
        guard let mark = marks[id] else { return false }
        if mark.frame != frame {
            mark.previousFrame = mark.frame
            mark.movedAtMs = nowMs
            mark.frame = frame
        }
        if let screen = mark.screen, let window = mark.window { mark.screenOrigin = origin(screen, window) }
        return mark.shown && !mark.placed
    }

    package func appeared(_ id: Int, kind: Kind, layers: [String]) {
        update(id, kind: kind, layers: layers)
        marks[id]?.shown = true
    }

    package func disappeared(_ id: Int) {
        marks[id]?.shown = false
    }

    package func remove(_ id: Int) {
        marks[id] = nil
    }

    package func place(_ id: Int, window: Window, screen: Screen?, presented: Screen?, origin: SessionPoint?) {
        guard let mark = marks[id] else { return }
        mark.window = window
        mark.screen = screen
        mark.presented = presented
        mark.screenOrigin = origin
        mark.placed = true
    }

    package func isIn(_ window: Window, _ mark: Mark) -> Bool {
        mark.window === window || (!mark.placed && mark.window == nil)
    }

    package func tapTarget(at point: SessionPoint, in window: Window, front: Screen?,
                           reaches: (SessionRect) -> Bool) -> String? {
        var found: [SessionRules.TapMark] = []
        for id in marks.keys.sorted() {
            guard let mark = marks[id], mark.shown, isIn(window, mark), let frame = mark.frame else { continue }
            let kind: SessionRules.TapMark.Kind
            switch mark.kind {
            case .target(let name): kind = .target(name)
            case .layer: kind = .layer
            case .mask, .noCapture: continue
            }
            guard mark.presented === front, frame.contains(point), reaches(frame) else { continue }
            found.append(.init(kind: kind, frame: frame, layers: mark.layers))
        }
        return SessionRules.tapTarget(x: point.x, y: point.y, marks: found)
    }

    package func frame(of name: String, in window: Window) -> SessionRect? {
        for id in marks.keys.sorted() {
            if let mark = marks[id], mark.shown, mark.kind == .target(name), isIn(window, mark) { return mark.frame }
        }
        return nil
    }

    package func masks(in window: Window, bounds: SessionRect, nowMs: Double,
                       origins: (Screen) -> [SessionPoint?]) -> [SessionRect?] {
        var parts: [SessionRect?] = []
        for id in marks.keys.sorted() {
            guard let mark = marks[id], mark.kind == .mask, mark.shown, isIn(window, mark) else { continue }
            guard let frame = mark.frame else {
                parts.append(nil)
                continue
            }
            var drawn = frame
            if let previous = mark.previousFrame, nowMs - mark.movedAtMs < SessionRules.markMoveMs { drawn = drawn.union(previous) }
            if let screen = mark.screen, let placedAt = mark.screenOrigin {
                for origin in origins(screen) {
                    guard let origin, origin != placedAt else { continue }
                    drawn = drawn.union(frame.offsetBy(dx: origin.x - placedAt.x, dy: origin.y - placedAt.y))
                }
            }
            guard drawn.isFinite else {
                parts.append(nil)
                continue
            }
            guard let cut = drawn.intersection(bounds) else { continue }
            parts.append(cut)
        }
        return parts
    }

    package func hasNoCapture(on screen: Screen) -> Bool {
        marks.values.contains { $0.kind == .noCapture && $0.screen === screen }
    }

    package func hasNoCaptureWithoutScreen() -> Bool {
        marks.values.contains { $0.kind == .noCapture && $0.shown && $0.screen == nil }
    }
}
