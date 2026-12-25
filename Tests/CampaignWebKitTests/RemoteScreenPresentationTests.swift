import CampaignCore
import CampaignTesting
@testable import CampaignWebKit
import Testing

@MainActor
private final class Screen {
    var attachesAtMs: Int? = 0
    var appearsAtMs = 0
    var looksStill = false
    var ignoresDismiss = 0
    var leavesAtMs: Int?
    var neverSettles = false
    var isCovered = false
    private(set) var isGone = false
    private(set) var dismissedAtMs: [Int] = []
    let clock = SteppedRemoteScreenClock()

    var isAttached: Bool {
        guard let attachesAtMs, !isGone else { return false }
        if let leavesAtMs, clock.nowMs() >= leavesAtMs { return false }
        return clock.nowMs() >= attachesAtMs
    }

    lazy var presentation = RemoteScreenPresentation(isAttached: { [unowned self] in isAttached }, isLeaving: { false },
                                                     isMoving: { [unowned self] in neverSettles || !looksStill && isAttached && clock.nowMs() < appearsAtMs },
                                                     isCovered: { [unowned self] in isCovered },
                                                     dismiss: { [unowned self] _, finish in
        dismissedAtMs.append(clock.nowMs())
        if ignoresDismiss > 0 { ignoresDismiss -= 1 } else { isGone = true }
        finish()
    })

    func appear() {
        clock.advance(ms: appearsAtMs)
        presentation.appear()
    }

    func close() async {
        var isClosed = false
        let closing = Task {
            await presentation.close(animated: true, clock: clock)
            isClosed = true
        }
        while !isClosed, !Task.isCancelled {
            for _ in 0..<20 { await Task.yield() }
            guard !isClosed else { break }
            clock.advance(ms: RemoteScreenPresentation.checkEveryMs)
            if isAttached, clock.nowMs() >= appearsAtMs { presentation.appear() }
        }
        await closing.value
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RemoteScreenPresentationTests {
    @Test func aScreenThatHasAppearedIsDismissedOnceWithoutWaiting() async {
        let screen = Screen()
        screen.appear()
        await screen.close()
        #expect(screen.dismissedAtMs == [0])
        #expect(screen.clock.nowMs() == 0)
        #expect(screen.isGone)
    }

    @Test(arguments: [false, true]) func aScreenAttachedAfterItWasRefusedIsDismissedUnlessAnotherIsOnTop(isCovered: Bool) async {
        let screen = Screen()
        screen.attachesAtMs = nil
        screen.isCovered = isCovered
        await screen.close()
        #expect(screen.dismissedAtMs.isEmpty)
        screen.attachesAtMs = 0
        #expect(!screen.presentation.appearUnlessRefused())
        #expect(screen.isGone == !isCovered)
        #expect(screen.dismissedAtMs.count == (isCovered ? 0 : 1))
    }

    @Test func aScreenNotAttachedYetIsDismissedAfterItHasAppeared() async {
        let screen = Screen()
        screen.attachesAtMs = 130
        screen.appearsAtMs = 600
        #expect(screen.presentation.isAwaited)
        await screen.close()
        #expect(screen.dismissedAtMs == [600])
        #expect(screen.isGone)
    }

    @Test func anAttachedScreenThatDoesNotLookLikeItIsMovingIsDismissedAfterItHasAppeared() async {
        let screen = Screen()
        screen.attachesAtMs = 130
        screen.appearsAtMs = 600
        screen.looksStill = true
        await screen.close()
        #expect(screen.dismissedAtMs == [600])
        #expect(screen.isGone)
    }

    @Test func aScreenThatIsNeverAttachedIsGivenUpAfterTheLimit() async {
        let screen = Screen()
        screen.attachesAtMs = nil
        await screen.close()
        #expect(screen.dismissedAtMs.isEmpty)
        #expect(screen.clock.nowMs() == RemoteScreenPresentation.waitMs)
        #expect(!screen.presentation.isAwaited)
        await screen.close()
        #expect(screen.clock.nowMs() == RemoteScreenPresentation.waitMs)
    }

    @Test func aScreenAlreadyClosedIsNotTakenForOneNotAttachedYet() async {
        let screen = Screen()
        screen.appear()
        await screen.close()
        #expect(!screen.presentation.isAwaited)
        #expect(!screen.presentation.isUp)
        await screen.close()
        #expect(screen.dismissedAtMs == [0])
        #expect(screen.clock.nowMs() == 0)
    }

    @Test func aScreenStillAppearingIsDismissedAfterItHasAppeared() async {
        let screen = Screen()
        screen.appearsAtMs = 250
        await screen.close()
        #expect(screen.dismissedAtMs == [250])
        #expect(screen.isGone)
    }

    @Test func aScreenThatLeavesWhileWaitingIsNotDismissedAgain() async {
        let screen = Screen()
        screen.appearsAtMs = 250
        screen.leavesAtMs = 250
        await screen.close()
        #expect(screen.dismissedAtMs.isEmpty)
    }

    @Test func anIgnoredDismissIsAskedForAgain() async {
        let screen = Screen()
        screen.appear()
        screen.ignoresDismiss = 1
        await screen.close()
        #expect(screen.dismissedAtMs.count == 2)
        #expect(screen.isGone)
    }

    @Test func aScreenThatNeverSettlesIsStillDismissed() async {
        let screen = Screen()
        screen.appear()
        screen.neverSettles = true
        await screen.close()
        #expect(screen.dismissedAtMs == [RemoteScreenPresentation.waitMs])
        #expect(screen.isGone)
    }
}
