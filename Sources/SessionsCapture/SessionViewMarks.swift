#if canImport(UIKit)
import QuartzCore
import SessionsCore
import UIKit

@MainActor
package final class SessionViewMarks {
    package static let shared = SessionViewMarks()
    package typealias Kind = SessionMarkBook<UIViewController, UIWindow>.Kind

    let book = SessionMarkBook<UIViewController, UIWindow>()
    package var windows: @MainActor () -> [UIWindow] = { SessionCapture.windows() }

    package init() {}

    package func update(_ id: Int, kind: Kind, layers: [String]) {
        book.update(id, kind: kind, layers: layers)
    }

    package func moved(_ id: Int, kind: Kind, layers: [String], frame: CGRect) {
        let needsPlace = book.moved(id, kind: kind, layers: layers, frame: frame.sessionRect, nowMs: CACurrentMediaTime() * 1000) { screen, window in
            Self.origin(of: screen, in: window, shown: false)
        }
        if needsPlace { placeScreen(of: id) }
    }

    package func appeared(_ id: Int, kind: Kind, layers: [String]) {
        book.appeared(id, kind: kind, layers: layers)
        placeScreen(of: id)
    }

    package func disappeared(_ id: Int) {
        book.disappeared(id)
    }

    package func remove(_ id: Int) {
        book.remove(id)
    }

    private func placeScreen(of id: Int) {
        guard let mark = book.marks[id] else { return }
        let candidates = windows().filter { !$0.isHidden && !SessionCapture.isSystemWindow($0) }
        guard let window = candidates.first(where: \.isKeyWindow) ?? candidates.first,
              let root = window.rootViewController else { return }
        let front = SessionRules.frontScreen(root: SessionFrontController(root, window: window), near: mark.frame?.mid)
        let screen = front.screen?.controller
        book.place(id, window: window, screen: screen, presented: front.presented?.controller,
                   origin: screen.flatMap { Self.origin(of: $0, in: window, shown: false) })
    }

    static func origin(of screen: UIViewController, in window: UIWindow, shown: Bool) -> SessionPoint? {
        guard let view = screen.viewIfLoaded, view.window === window else { return nil }
        guard shown else { return view.convert(CGPoint.zero, to: window).sessionPoint }
        guard let layer = view.layer.presentation(), let windowLayer = window.layer.presentation() else { return nil }
        return layer.convert(CGPoint.zero, to: windowLayer).sessionPoint
    }

    package func target(at point: CGPoint, in window: UIWindow) -> String? {
        let hit = window.hitTest(point, with: nil)
        var hosts: [SessionHost]?
        return book.tapTarget(at: point.sessionPoint, in: window, front: Self.frontController(in: window)) { frame in
            if hosts == nil { hosts = Self.hostingViews(in: window, touched: hit) }
            return SessionRules.touchReachesMark(frame: frame, touchHit: hit != nil, hosts: hosts ?? [])
        }
    }

    package func frame(of name: String, in window: UIWindow) -> CGRect? {
        book.frame(of: name, in: window).map { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h) }
    }

    package func masks(in window: UIWindow) -> [SessionRect?] {
        book.masks(in: window, bounds: window.bounds.sessionRect, nowMs: CACurrentMediaTime() * 1000) { screen in
            [Self.origin(of: screen, in: window, shown: false), Self.origin(of: screen, in: window, shown: true)]
        }
    }

    package func hasNoCapture(on controller: UIViewController) -> Bool {
        book.hasNoCapture(on: controller)
    }

    package func hasNoCaptureWithoutScreen() -> Bool {
        book.hasNoCaptureWithoutScreen()
    }

    static func frontController(in window: UIWindow) -> UIViewController? {
        var controller = window.rootViewController
        var front: UIViewController?
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            front = presented
            controller = presented
        }
        guard let front, front.viewIfLoaded?.window === window else { return nil }
        return front
    }

    static func hostingViews(in window: UIWindow, touched hit: UIView?) -> [SessionHost] {
        var found: [SessionHost] = []
        var visited = 0
        func visit(_ view: UIView, _ depth: Int) {
            visited += 1
            guard visited <= 10_000, !view.isHidden else { return }
            if NSStringFromClass(type(of: view)).contains("HostingView") {
                let inLine = hit.map { $0.isDescendant(of: view) || view.isDescendant(of: $0) } ?? true
                found.append(SessionHost(frame: view.convert(view.bounds, to: window).sessionRect, depth: depth, inLineWithTouch: inLine))
            }
            for child in view.subviews { visit(child, depth + 1) }
        }
        visit(window, 0)
        return found
    }
}

@MainActor
struct SessionFrontController: SessionFrontNode {
    let controller: UIViewController
    let window: UIWindow

    init(_ controller: UIViewController, window: UIWindow) {
        self.controller = controller
        self.window = window
    }

    var presentedInFront: SessionFrontController? {
        guard let next = controller.presentedViewController, !next.isBeingDismissed, !(next is UIAlertController) else { return nil }
        return SessionFrontController(next, window: window)
    }

    var frontStep: SessionFrontStep<SessionFrontController> {
        switch controller {
        case let tabs as UITabBarController:
            return .one(tabs.selectedViewController.map { SessionFrontController($0, window: window) })
        case let navigation as UINavigationController:
            return .one(navigation.topViewController.map { SessionFrontController($0, window: window) })
        default:
            let shown = controller.children.filter { $0.viewIfLoaded?.window === window }
            return .children(shown.map { (SessionFrontController($0, window: window), $0.view.convert($0.view.bounds, to: window).sessionRect) })
        }
    }
}

extension CGRect {
    var sessionRect: SessionRect { SessionRect(x: minX, y: minY, w: width, h: height) }
}

extension CGPoint {
    var sessionPoint: SessionPoint { SessionPoint(x: x, y: y) }
}
#endif
