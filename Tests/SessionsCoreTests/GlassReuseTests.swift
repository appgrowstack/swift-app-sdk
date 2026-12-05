import Testing
@testable import SessionsCore

struct GlassReuseTests {
    let bar = SessionRect(x: 0, y: 791, w: 402, h: 83)
    let lens = SessionRect(x: 25, y: 795, w: 77, h: 54)

    @Test("Nothing is reused before the first system snapshot")
    func firstFrame() {
        #expect(!SessionGlassReuse().canReuse([bar], nowMs: 0))
    }

    @Test("The glass of the last system snapshot is reused while it stays in place and is young")
    func reuse() {
        var reuse = SessionGlassReuse()
        reuse.taken([bar, lens], nowMs: 1_000)
        #expect(reuse.canReuse([bar, SessionRect(x: 25.2, y: 794.9, w: 77, h: 54)], nowMs: 10_999))
        #expect(!reuse.canReuse([bar, lens], nowMs: 11_000))
        #expect(!reuse.canReuse([bar, lens], nowMs: 999))
    }

    @Test("Glass that moved, appeared or went away asks for a new system snapshot")
    func changed() {
        var reuse = SessionGlassReuse()
        reuse.taken([bar, lens], nowMs: 0)
        #expect(!reuse.canReuse([bar, SessionRect(x: 93, y: 795, w: 77, h: 54)], nowMs: 100))
        #expect(!reuse.canReuse([bar], nowMs: 100))
        #expect(!reuse.canReuse([], nowMs: 100))
    }

    @Test("A new screen or session drops what was kept")
    func cleared() {
        var reuse = SessionGlassReuse()
        reuse.taken([bar], nowMs: 0)
        reuse.clear()
        #expect(!reuse.canReuse([bar], nowMs: 100))
    }
}
