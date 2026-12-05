#if canImport(UIKit)
import SwiftUI
import Testing
import UIKit
@testable import SessionsCapture
import SessionsSwiftUI

@MainActor
@Suite(.serialized)
struct TapTargetOnScreenTests {
    struct Home: View {
        var layered: Bool

        var body: some View {
            TabView {
                ZStack {
                    VStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { index in
                            Button("row \(index)") {}.frame(maxWidth: .infinity, minHeight: 100).sessionTarget("habit_row")
                        }
                    }
                    dialog
                }
                .tabItem { Label("Home", systemImage: "house") }
            }
        }

        @ViewBuilder var dialog: some View {
            let content = ZStack {
                Color.black.opacity(0.3).ignoresSafeArea()
                VStack {
                    Text("Terms")
                    Button("Agree") {}.padding().sessionTarget("agree")
                }
                .padding(40)
                .background(Color.white)
            }
            if layered { content.sessionLayer() } else { content }
        }
    }

    func window(_ view: some View) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        SessionViewMarks.shared.windows = { [weak window] in window.map { [$0] } ?? [] }
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
        }
        return window
    }

    func frame(of name: String, in window: UIWindow) -> CGRect? {
        SessionViewMarks.shared.frame(of: name, in: window)
    }

    @Test func aTapOnALayerIsNamedByTheLayerNotTheRowUnderIt() throws {
        let window = window(Home(layered: true))
        let agree = try #require(frame(of: "agree", in: window))
        #expect(SessionCapture.targetName(at: CGPoint(x: agree.midX, y: agree.midY), in: window) == "agree")
        #expect(SessionCapture.targetName(at: CGPoint(x: agree.midX, y: agree.minY - 20), in: window) == nil)
        #expect(SessionCapture.targetName(at: CGPoint(x: 20, y: 150), in: window) == nil)
    }

    @Test func withoutTheLayerTheRowUnderTheDialogNamesTheTap() throws {
        let window = window(Home(layered: false))
        let agree = try #require(frame(of: "agree", in: window))
        #expect(SessionCapture.targetName(at: CGPoint(x: agree.midX, y: agree.midY), in: window) == "agree")
        #expect(SessionCapture.targetName(at: CGPoint(x: agree.midX, y: agree.minY - 20), in: window) == "habit_row")
    }

    @Test func aTapOnTheTabBarIsNotNamedByTheRowUnderIt() throws {
        let window = window(Home(layered: false))
        let tabBar = try #require(Self.first(UITabBar.self, in: window))
        let button = try #require(tabBar.subviews.flatMap(\.subviews).first { $0.isUserInteractionEnabled && $0.bounds.width > 0 })
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
        #expect(window.hitTest(point, with: nil)?.isDescendant(of: tabBar) == true)
        #expect(SessionViewMarks.shared.target(at: point, in: window) == nil)
    }

    @Test func aRowOfAListKeepsItsName() throws {
        let window = window(List(0..<5, id: \.self) { index in
            Text("row \(index)").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .onTapGesture {}.sessionTarget("habit_row")
        })
        let row = try #require(frame(of: "habit_row", in: window))
        #expect(SessionCapture.targetName(at: CGPoint(x: row.midX, y: row.midY), in: window) == "habit_row")
        let plain = self.window(List(0..<5, id: \.self) { index in Text("row \(index)").sessionTarget("habit_row") })
        let plainRow = try #require(frame(of: "habit_row", in: plain))
        #expect(SessionCapture.targetName(at: CGPoint(x: plainRow.midX, y: plainRow.midY), in: plain) == "habit_row")
    }

    @Test func theSystemsOwnIdentifiersAreNotNames() {
        let view = UIView()
        #expect(SessionCapture.isSystemIdentifier("pencil", on: view))
        #expect(SessionCapture.isSystemIdentifier("book", on: view))
        #expect(SessionCapture.isSystemIdentifier("chevron.backward", on: view))
        #expect(SessionCapture.isSystemIdentifier("PopoverDismissRegion", on: view))
        #expect(!SessionCapture.isSystemIdentifier("save_habit", on: view))
    }

    struct PlainUIView: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView { UIView() }
        func updateUIView(_ view: UIView, context: Context) {}
    }

    @Test func aMarkAddsNoUIKitView() throws {
        func views(_ view: some View) -> Int {
            let window = window(ZStack { Color.white; view.frame(width: 100, height: 100) })
            func count(_ view: UIView) -> Int { 1 + view.subviews.map(count).reduce(0, +) }
            return count(window)
        }
        let bare = views(Color.white)
        #expect(views(Color.white.background(PlainUIView())) > bare)
        #expect(views(Color.white.sessionMask()) == bare)
        #expect(views(Color.white.sessionTarget("card")) == bare)
        #expect(views(Color.white.sessionLayer()) == bare)
        #expect(views(Color.white.sessionNoCapture()) == bare)
    }

    @Test func aMarkInsideADrawingGroupIsStillFound() throws {
        let window = window(ZStack {
            Color.white
            Color.white.frame(width: 200, height: 200).sessionMask().sessionTarget("card")
        }.drawingGroup())
        let card = try #require(frame(of: "card", in: window))
        #expect(abs(card.width - 200) < 1 && abs(card.height - 200) < 1)
        #expect(SessionCapture.targetName(at: CGPoint(x: card.midX, y: card.midY), in: window) == "card")
        let masks = SessionViewMarks.shared.masks(in: window).compactMap { $0 }
        #expect(masks.contains { abs($0.w - 200) < 1 && abs($0.h - 200) < 1 && abs($0.x - card.minX) < 1 && abs($0.y - card.minY) < 1 })
    }

    @Test func aMaskThatLeavesIsNoLongerPainted() throws {
        let window = window(Color.white.frame(width: 120, height: 60).sessionMask())
        #expect(SessionViewMarks.shared.masks(in: window).compactMap { $0 }.contains { abs($0.w - 120) < 1 && abs($0.h - 60) < 1 })
        window.rootViewController = UIHostingController(rootView: Color.white)
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
        }
        #expect(!SessionViewMarks.shared.masks(in: window).compactMap { $0 }.contains { abs($0.w - 120) < 1 && abs($0.h - 60) < 1 })
    }

    @Test func aMaskOnAHostingViewLaidLowIsWhereItIsDrawn() throws {
        let window = window(Color.white)
        let root = UIViewController()
        let child = UIHostingController(rootView: Color.white.frame(width: 100, height: 50).sessionMask().sessionTarget("low"))
        root.addChild(child)
        root.view.addSubview(child.view)
        child.view.frame = CGRect(x: 0, y: 500, width: 400, height: 300)
        child.didMove(toParent: root)
        window.rootViewController = root
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
        }
        let mask = try #require(SessionViewMarks.shared.masks(in: window).compactMap { $0 }.first { abs($0.w - 100) < 1 && abs($0.h - 50) < 1 })
        #expect(abs(mask.x - 150) < 1 && abs(mask.y - 625) < 1)
        #expect(SessionCapture.targetName(at: CGPoint(x: 200, y: 650), in: window) == "low")
        #expect(SessionCapture.targetName(at: CGPoint(x: 200, y: 150), in: window) == nil)
    }

    @Test func aScreenMarkedNotToCaptureIsFoundOnItsController() throws {
        let window = window(Color.white.sessionNoCapture().drawingGroup())
        let root = try #require(window.rootViewController)
        #expect(SessionViewMarks.shared.hasNoCapture(on: root))
        let other = self.window(Color.white)
        #expect(!SessionViewMarks.shared.hasNoCapture(on: try #require(other.rootViewController)))
    }

    static func first<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews { if let found = first(type, in: child) { return found } }
        return nil
    }
}
#endif
