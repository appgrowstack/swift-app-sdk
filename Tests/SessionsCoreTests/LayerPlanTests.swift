import Testing
@testable import SessionsCore

struct FakeLayer: SessionLayerNode {
    var name: String
    var isShown = true
    var kind = SessionLayerKind.drawn
    var hasShadow = false
    var clipsToBounds = false
    var frameInRoot: SessionRect
    var drawnInRoot: SessionRect
    var children: [FakeLayer] = []

    init(_ name: String, _ frame: SessionRect, drawn: SessionRect? = nil, kind: SessionLayerKind = .drawn, shadow: Bool = false,
         clips: Bool = false, shown: Bool = true, _ children: FakeLayer...) {
        self.name = name
        self.frameInRoot = frame
        self.drawnInRoot = drawn ?? frame
        self.kind = kind
        self.hasShadow = shadow
        self.clipsToBounds = clips
        self.isShown = shown
        self.children = children
    }

    func forEachChild(_ body: (FakeLayer) -> Void) {
        children.forEach(body)
    }
}

@MainActor
struct LayerPlanTests {
    let screen = SessionRect(x: 0, y: 0, w: 390, h: 844)

    func plan(_ root: FakeLayer, limit: Int = 10_000) -> SessionLayerPlan<FakeLayer>? {
        SessionRules.layerPlan(root: root, visible: screen, limit: limit)
    }

    func hidden(_ root: FakeLayer) -> [String] { plan(root)?.hide.map(\.name) ?? [] }

    func card(_ name: String, x: Double) -> FakeLayer {
        FakeLayer(name, SessionRect(x: x, y: 100, w: 330, h: 370), shadow: true,
                  FakeLayer("\(name).image", SessionRect(x: x + 100, y: 150, w: 118, h: 118), kind: .image))
    }

    @Test("Cards scrolled out of a clipping carousel are hidden whole, the one in view is drawn")
    func carousel() {
        let content = FakeLayer("content", SessionRect(x: 0, y: 100, w: 2030, h: 370),
                                card("a", x: 30), card("b", x: 400), card("c", x: 770))
        let root = FakeLayer("root", screen, FakeLayer("carousel", SessionRect(x: 0, y: 100, w: 390, h: 370), clips: true, content))
        let plan = plan(root)
        #expect(plan?.hide.map(\.name) == ["b", "c"])
        #expect(plan?.unshadow.map(\.name) == ["a"])
        #expect(plan?.images.map(\.name) == ["a.image"])
    }

    @Test("Rows below the bottom of the screen are hidden")
    func belowTheScreen() {
        let rows = FakeLayer("rows", SessionRect(x: 0, y: 0, w: 390, h: 1321),
                             FakeLayer("top", SessionRect(x: 0, y: 700, w: 390, h: 96)),
                             FakeLayer("below", SessionRect(x: 0, y: 900, w: 390, h: 96)))
        #expect(hidden(FakeLayer("root", screen, rows)) == ["below"])
    }

    @Test("A border that reaches into the screen keeps its layer")
    func borderReachesIn() {
        let framed = FakeLayer("framed", SessionRect(x: 0, y: 845, w: 390, h: 96), drawn: SessionRect(x: -2, y: 843, w: 394, h: 100))
        #expect(hidden(FakeLayer("root", screen, framed)).isEmpty)
    }

    @Test("A layer outside the screen stays when a sublayer it does not clip is inside")
    func childReachesIn() {
        let parent = FakeLayer("parent", SessionRect(x: 0, y: 900, w: 10, h: 10), FakeLayer("child", SessionRect(x: 0, y: 100, w: 50, h: 50)))
        #expect(hidden(FakeLayer("root", screen, parent)).isEmpty)
    }

    @Test("Liquid Glass is hidden from the layer drawing and its area on screen is kept for the system snapshot")
    func liquidGlass() {
        let lens = FakeLayer("lens", SessionRect(x: 25, y: 795, w: 77, h: 54), kind: .glass)
        let bar = FakeLayer("bar", SessionRect(x: 0, y: 791, w: 402, h: 83), kind: .glass)
        let below = FakeLayer("below", SessionRect(x: 0, y: 900, w: 402, h: 83), kind: .glass)
        let plan = plan(FakeLayer("root", screen, FakeLayer("tabs", SessionRect(x: 0, y: 791, w: 402, h: 83), lens, bar), below))
        #expect(plan?.hide.map(\.name) == ["lens", "bar", "below"])
        #expect(plan?.glass == [SessionRect(x: 25, y: 795, w: 77, h: 49), SessionRect(x: 0, y: 791, w: 390, h: 53)])
    }

    @Test("Glass inside a branch that is off screen is dropped with the branch")
    func glassOffScreen() {
        let sheet = FakeLayer("sheet", SessionRect(x: 0, y: 900, w: 390, h: 300), clips: true,
                              FakeLayer("button", SessionRect(x: 20, y: 950, w: 60, h: 60), kind: .glass))
        let plan = plan(FakeLayer("root", screen, sheet))
        #expect(plan?.hide.map(\.name) == ["sheet"])
        #expect(plan?.glass.isEmpty == true)
    }

    @Test("Glass and other effects the layer drawing cannot copy are hidden with what is inside them")
    func effects() {
        let glass = FakeLayer("glass", SessionRect(x: 0, y: 791, w: 390, h: 53), kind: .effect,
                              FakeLayer("glass.content", SessionRect(x: 0, y: 791, w: 390, h: 53), shadow: true))
        let icon = FakeLayer("icon", SessionRect(x: 40, y: 800, w: 30, h: 30))
        let plan = plan(FakeLayer("root", screen, FakeLayer("bar", SessionRect(x: 0, y: 791, w: 390, h: 53), glass, icon)))
        #expect(plan?.hide.map(\.name) == ["glass"])
        #expect(plan?.unshadow.isEmpty == true)
        #expect(plan?.external == false)
    }

    @Test("Web, video and Metal content on screen asks for the system snapshot, the same off screen does not")
    func external() {
        let web = FakeLayer("web", SessionRect(x: 0, y: 100, w: 390, h: 600), kind: .external)
        #expect(plan(FakeLayer("root", screen, web))?.external == true)
        let below = FakeLayer("web", SessionRect(x: 0, y: 900, w: 390, h: 600), kind: .external)
        #expect(plan(FakeLayer("root", screen, below))?.external == false)
    }

    @Test("Layers that are not shown and branches with broken frames are left alone")
    func leftAlone() {
        let notShown = FakeLayer("notShown", SessionRect(x: 0, y: 900, w: 10, h: 10), shown: false)
        let broken = FakeLayer("broken", SessionRect(x: .nan, y: 0, w: 10, h: 10))
        #expect(hidden(FakeLayer("root", screen, notShown, broken)).isEmpty)
    }

    @Test("A tree too large to walk has no plan")
    func tooLarge() {
        var root = FakeLayer("root", screen)
        root.children = (0..<20).map { FakeLayer("row\($0)", SessionRect(x: 0, y: 900 + Double($0) * 50, w: 390, h: 50)) }
        #expect(plan(root)?.hide.count == 20)
        #expect(plan(root, limit: 10) == nil)
    }
}
