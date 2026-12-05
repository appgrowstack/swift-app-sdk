import Testing
@testable import SessionsCore

struct SessionReplayRendererTests {
    @Test("A screen seen for the first time is drawn both ways once and compared")
    func firstVisit() {
        let choice = SessionReplayRendererChoice()
        #expect(choice.plan(screen: "home") == .both)
        #expect(choice.plan(screen: nil) == .one(.hierarchy))
    }

    @Test("The layer is used only on screens where it looked the same and only when it is clearly faster")
    func layerWhenSameAndFaster() {
        var choice = SessionReplayRendererChoice()
        choice.compared(screen: "home", same: true, hierarchyMs: 40, layerMs: 12)
        choice.compared(screen: "tabs", same: false, hierarchyMs: 40, layerMs: 12)
        #expect(choice.plan(screen: "home") == .one(.layer))
        #expect(choice.plan(screen: "tabs") == .one(.hierarchy))

        var slower = SessionReplayRendererChoice()
        slower.compared(screen: "home", same: true, hierarchyMs: 14, layerMs: 13)
        #expect(slower.plan(screen: "home") == .one(.hierarchy))
    }

    @Test("Later timings can turn the choice back")
    func later() {
        var choice = SessionReplayRendererChoice()
        choice.compared(screen: "home", same: true, hierarchyMs: 40, layerMs: 12)
        for _ in 0..<9 { choice.spent(.layer, ms: 45) }
        #expect(choice.plan(screen: "home") == .one(.hierarchy))
    }

    @Test("Two renders are the same when under 0.1% of pixels differ by more than 32 levels")
    func sameRender() {
        let a = [UInt8](repeating: 200, count: 10_000)
        var icon = a
        for i in 0..<10 { icon[i] = 20 }
        var tabs = a
        for i in 0..<80 { tabs[i] = 20 }
        var noise = a
        for i in 0..<5000 { noise[i] = 220 }
        #expect(SessionReplayRendererChoice.sameRender(a, icon))
        #expect(!SessionReplayRendererChoice.sameRender(a, tabs))
        #expect(SessionReplayRendererChoice.sameRender(a, noise))
        #expect(!SessionReplayRendererChoice.sameRender(a, []))
    }
}
