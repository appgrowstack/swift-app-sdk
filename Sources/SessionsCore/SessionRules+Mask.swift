import Foundation

extension SessionRules {
    public struct PixelRect: Sendable, Equatable {
        public var x: Int
        public var y: Int
        public var w: Int
        public var h: Int

        public init(x: Int, y: Int, w: Int, h: Int) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
    }

    public struct MaskRects: Sendable, Equatable {
        public var drop: Bool
        public var reason: SessionBlankReason?
        public var rects: [PixelRect]
    }

    package static func maskRects(scale: Double, imageW: Int, imageH: Int, rects: [SessionRect?]) -> MaskRects {
        var out: [PixelRect] = []
        for rect in rects {
            guard let rect, rect.x.isFinite, rect.y.isFinite, rect.w.isFinite, rect.h.isFinite, scale.isFinite, scale > 0 else {
                return MaskRects(drop: true, reason: .maskingFailed, rects: [])
            }
            let left = max(0, Int(floor(rect.x * scale + 1e-9)))
            let top = max(0, Int(floor(rect.y * scale + 1e-9)))
            let right = min(imageW, Int(ceil((rect.x + rect.w) * scale - 1e-9)))
            let bottom = min(imageH, Int(ceil((rect.y + rect.h) * scale - 1e-9)))
            guard right > left, bottom > top else { continue }
            out.append(PixelRect(x: left, y: top, w: right - left, h: bottom - top))
        }
        return MaskRects(drop: false, reason: nil, rects: out)
    }
}

@MainActor
public protocol SessionMaskNode {
    var isShown: Bool { get }
    var hidesWhole: Bool { get }
    var frameInWindow: SessionRect? { get }
    var children: [Self] { get }
}

extension SessionRules {
    package static let maskBudgetMs: Double = 16

    @MainActor
    package static func partsToHide<Node: SessionMaskNode>(root: Node, bounds: SessionRect, limit: Int = 10_000) -> [SessionRect?] {
        var parts: [SessionRect?] = []
        var visited = 0
        var tooMany = false
        func visit(_ node: Node) {
            visited += 1
            guard visited <= limit else { tooMany = true; return }
            guard node.isShown else { return }
            guard node.hidesWhole else {
                node.children.forEach(visit)
                return
            }
            guard let frame = node.frameInWindow, frame.x.isFinite, frame.y.isFinite, frame.w.isFinite, frame.h.isFinite else {
                parts.append(nil)
                return
            }
            let left = max(frame.x, bounds.x)
            let top = max(frame.y, bounds.y)
            let right = min(frame.x + frame.w, bounds.x + bounds.w)
            let bottom = min(frame.y + frame.h, bounds.y + bounds.h)
            guard right > left, bottom > top else { return }
            parts.append(SessionRect(x: left, y: top, w: right - left, h: bottom - top))
        }
        visit(root)
        if tooMany { parts.append(nil) }
        return parts
    }

    package static func maskRects(scale: Double, imageW: Int, imageH: Int, budgetMs: Double = SessionRules.maskBudgetMs,
                                 nowMs: () -> Double, find: () throws -> [SessionRect?]) -> MaskRects {
        let dropped = MaskRects(drop: true, reason: .maskingFailed, rects: [])
        let started = nowMs()
        guard let parts = try? find() else { return dropped }
        let planned = maskRects(scale: scale, imageW: imageW, imageH: imageH, rects: parts)
        guard nowMs() - started <= budgetMs else { return dropped }
        return planned
    }
}
