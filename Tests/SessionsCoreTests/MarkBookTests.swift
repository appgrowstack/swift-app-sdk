import Testing
@testable import SessionsCore

final class FakeController {}
final class FakeWindow {}

@MainActor
struct MarkBookTests {
    let window = FakeWindow()
    let bounds = SessionRect(x: 0, y: 0, w: 400, h: 800)

    func book() -> SessionMarkBook<FakeController, FakeWindow> { SessionMarkBook() }

    @Test func aShownTargetNamesATapOnItsScreen() {
        let book = book()
        let screen = FakeController()
        _ = book.moved(1, kind: .target("save"), layers: [], frame: SessionRect(x: 10, y: 10, w: 100, h: 40), nowMs: 0) { _, _ in nil }
        book.appeared(1, kind: .target("save"), layers: [])
        book.place(1, window: window, screen: screen, presented: nil, origin: nil)
        #expect(book.tapTarget(at: SessionPoint(x: 50, y: 30), in: window, front: nil) { _ in true } == "save")
        #expect(book.tapTarget(at: SessionPoint(x: 50, y: 80), in: window, front: nil) { _ in true } == nil)
        #expect(book.tapTarget(at: SessionPoint(x: 50, y: 30), in: window, front: nil) { _ in false } == nil)
        #expect(book.tapTarget(at: SessionPoint(x: 50, y: 30), in: window, front: FakeController()) { _ in true } == nil)
        book.disappeared(1)
        #expect(book.tapTarget(at: SessionPoint(x: 50, y: 30), in: window, front: nil) { _ in true } == nil)
    }

    @Test func movedAsksForPlacingOnceShown() {
        let book = book()
        book.appeared(1, kind: .mask, layers: [])
        #expect(book.moved(1, kind: .mask, layers: [], frame: SessionRect(x: 0, y: 0, w: 10, h: 10), nowMs: 0) { _, _ in nil })
        book.place(1, window: window, screen: nil, presented: nil, origin: nil)
        #expect(!book.moved(1, kind: .mask, layers: [], frame: SessionRect(x: 0, y: 0, w: 10, h: 10), nowMs: 0) { _, _ in nil })
    }

    @Test func aMaskNotYetPlacedDropsTheFrame() {
        let book = book()
        book.appeared(1, kind: .mask, layers: [])
        #expect(book.masks(in: window, bounds: bounds, nowMs: 0) { _ in [] } == [nil])
    }

    @Test func aMaskThatMovedIsCoveredAtBothPlacesForHalfASecond() {
        let book = book()
        book.appeared(1, kind: .mask, layers: [])
        _ = book.moved(1, kind: .mask, layers: [], frame: SessionRect(x: 0, y: 100, w: 100, h: 50), nowMs: 0) { _, _ in nil }
        _ = book.moved(1, kind: .mask, layers: [], frame: SessionRect(x: 0, y: 300, w: 100, h: 50), nowMs: 1000) { _, _ in nil }
        #expect(book.masks(in: window, bounds: bounds, nowMs: 1200) { _ in [] } == [SessionRect(x: 0, y: 100, w: 100, h: 250)])
        #expect(book.masks(in: window, bounds: bounds, nowMs: 1600) { _ in [] } == [SessionRect(x: 0, y: 300, w: 100, h: 50)])
    }

    @Test func aMaskFollowsItsScreenAndIsCutToTheWindow() {
        let book = book()
        let screen = FakeController()
        book.appeared(1, kind: .mask, layers: [])
        _ = book.moved(1, kind: .mask, layers: [], frame: SessionRect(x: 0, y: 700, w: 100, h: 50), nowMs: 0) { _, _ in nil }
        book.place(1, window: window, screen: screen, presented: nil, origin: SessionPoint(x: 0, y: 0))
        let parts = book.masks(in: window, bounds: bounds, nowMs: 10_000) { _ in [SessionPoint(x: 0, y: 0), SessionPoint(x: 0, y: 80)] }
        #expect(parts == [SessionRect(x: 0, y: 700, w: 100, h: 100)])
        let gone = book.masks(in: window, bounds: bounds, nowMs: 10_000) { _ in [nil, SessionPoint(x: 0, y: 0)] }
        #expect(gone == [SessionRect(x: 0, y: 700, w: 100, h: 50)])
    }

    @Test func noCaptureMarks() {
        let book = book()
        var screen: FakeController? = FakeController()
        book.update(1, kind: .noCapture, layers: [])
        book.place(1, window: window, screen: screen, presented: nil, origin: nil)
        #expect(book.hasNoCapture(on: screen!))
        #expect(!book.hasNoCaptureWithoutScreen())
        book.appeared(1, kind: .noCapture, layers: [])
        screen = nil
        #expect(book.hasNoCaptureWithoutScreen())
    }

    @Test func theTouchMustReachTheDeepestHostHoldingTheMark() {
        let mark = SessionRect(x: 10, y: 10, w: 50, h: 50)
        let outer = SessionHost(frame: SessionRect(x: 0, y: 0, w: 400, h: 800), depth: 1, inLineWithTouch: true)
        let inner = SessionHost(frame: SessionRect(x: 0, y: 0, w: 200, h: 200), depth: 5, inLineWithTouch: false)
        #expect(!SessionRules.touchReachesMark(frame: mark, touchHit: true, hosts: [outer, inner]))
        #expect(SessionRules.touchReachesMark(frame: mark, touchHit: true, hosts: [outer]))
        #expect(SessionRules.touchReachesMark(frame: mark, touchHit: false, hosts: [inner]))
        #expect(SessionRules.touchReachesMark(frame: mark, touchHit: true, hosts: []))
        let wide = SessionRect(x: -100, y: 10, w: 300, h: 50)
        #expect(!SessionRules.touchReachesMark(frame: wide, touchHit: true, hosts: [outer, inner]))
    }
}

@MainActor
struct FrontNode: SessionFrontNode {
    var name: String
    var presentedNode: [FrontNode] = []
    var step: Step = .leaf

    indirect enum Step {
        case leaf
        case one(FrontNode)
        case children([(FrontNode, SessionRect)])
    }

    var presentedInFront: FrontNode? { presentedNode.first }

    var frontStep: SessionFrontStep<FrontNode> {
        switch step {
        case .leaf: .one(nil)
        case .one(let node): .one(node)
        case .children(let shown): .children(shown.map { (node: $0.0, frame: $0.1) })
        }
    }
}

@MainActor
struct FrontScreenTests {
    @Test func walksPresentedThenTabsAndStacks() {
        let top = FrontNode(name: "detail")
        let stack = FrontNode(name: "nav", step: .one(top))
        let sheet = FrontNode(name: "sheet", step: .one(stack))
        let root = FrontNode(name: "tabs", presentedNode: [sheet], step: .one(FrontNode(name: "home")))
        let front = SessionRules.frontScreen(root: root, near: nil)
        #expect(front.screen?.name == "detail")
        #expect(front.presented?.name == "sheet")
    }

    @Test func sideBySideChildrenTakeTheOneUnderThePoint() {
        let left = FrontNode(name: "list")
        let right = FrontNode(name: "detail")
        let split = FrontNode(name: "split", step: .children([(left, SessionRect(x: 0, y: 0, w: 300, h: 800)),
                                                               (right, SessionRect(x: 300, y: 0, w: 700, h: 800))]))
        #expect(SessionRules.frontScreen(root: split, near: SessionPoint(x: 500, y: 10)).screen?.name == "detail")
        #expect(SessionRules.frontScreen(root: split, near: SessionPoint(x: 10, y: 10)).screen?.name == "list")
        #expect(SessionRules.frontScreen(root: split, near: nil).screen?.name == "split")
        #expect(SessionRules.frontScreen(root: split, near: nil).presented == nil)
        #expect(SessionRules.frontScreen(root: FrontNode?.none, near: nil).screen == nil)
    }
}
