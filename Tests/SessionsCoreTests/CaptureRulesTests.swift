import Testing
@testable import SessionsCore

struct CaptureRulesTests {
    @Test func targetNamesAreSnakeCase() {
        #expect(SessionRules.targetName("Save Habit") == "save_habit")
        #expect(SessionRules.targetName("  add--item 2 ") == "add_item_2")
        #expect(SessionRules.targetName("2fa") == nil)
        #expect(SessionRules.targetName("日本語") == nil)
        #expect(SessionRules.targetName(String(repeating: "a", count: 60))?.count == 48)
    }

    @Test func privateSystemClasses() {
        #expect(SessionRules.isPrivateSystemClass("_UIButtonBarButton"))
        #expect(SessionRules.isPrivateSystemClass("SwiftUI._UIInheritedView"))
        #expect(SessionRules.isPrivateSystemClass("_TtGC7SwiftUI14_UIHostingViewV4Home_"))
        #expect(!SessionRules.isPrivateSystemClass("_TtC5MyAppP33_0123456789ABCDEF10HabitButton"))
        #expect(!SessionRules.isPrivateSystemClass("MyApp.HabitButton"))
        #expect(!SessionRules.isPrivateSystemClass("UIButton"))
    }

    @Test func systemIdentifiers() {
        #expect(SessionRules.isSystemIdentifier("PopoverDismissRegion", className: "UIView", isSymbolName: false))
        #expect(SessionRules.isSystemIdentifier("pencil", className: "UIView", isSymbolName: true))
        #expect(SessionRules.isSystemIdentifier("save", className: "_UIButtonBarButton", isSymbolName: false))
        #expect(!SessionRules.isSystemIdentifier("save_habit", className: "UIView", isSymbolName: false))
    }

    @Test func accessibleNameSkipsTextInputsAndSystemNames() {
        let chain: [SessionRules.AccessibleView] = [
            .init(className: "UITextField", isTextInput: true, identifier: "email_field"),
            .init(className: "UIImageView", identifier: "pencil", isSymbolName: true),
            .init(className: "UIView", identifier: nil),
            .init(className: "MyApp.Row", identifier: "Habit Row"),
        ]
        #expect(SessionRules.accessibleName(chain) == "habit_row")
    }

    @Test func accessibleNameLooksEightViewsUp() {
        let plain = SessionRules.AccessibleView(className: "UIView", identifier: nil)
        let named = SessionRules.AccessibleView(className: "UIView", identifier: "far")
        #expect(SessionRules.accessibleName(Array(repeating: plain, count: 7) + [named]) == "far")
        #expect(SessionRules.accessibleName(Array(repeating: plain, count: 8) + [named]) == nil)
    }

    @Test func systemAndAlertWindows() {
        #expect(SessionRules.isSystemWindow(className: "UIRemoteKeyboardWindow"))
        #expect(SessionRules.isSystemWindow(className: "UITextEffectsWindow"))
        #expect(!SessionRules.isSystemWindow(className: "UIWindow"))
        #expect(SessionRules.isAlertWindow(className: "_UIAlertControllerShimPresenterWindow"))
    }

    @Test func aDragIsNotATap() {
        #expect(SessionRules.isTap(fromX: 0, fromY: 0, toX: 6, toY: 7))
        #expect(!SessionRules.isTap(fromX: 0, fromY: 0, toX: 6, toY: 8))
    }

    @Test func theMainScrollViewIsTheLargestWideOne() {
        let candidates: [SessionRules.ScrollCandidate] = [
            .init(width: 100, height: 800, contentHeight: 2000),
            .init(width: 390, height: 600, contentHeight: 2000),
            .init(width: 390, height: 700, contentHeight: 0),
            .init(width: 390, height: 800, contentHeight: 900, isTextView: true),
            .init(width: 300, height: 500, contentHeight: 900),
        ]
        #expect(SessionRules.mainScrollView(candidates, windowWidth: 390) == 1)
        #expect(SessionRules.mainScrollView([candidates[0]], windowWidth: 390) == nil)
    }

    @Test func scrollSampleTakesTheInsetOff() {
        let sample = SessionRules.scrollSample(offsetY: -100, insetTop: 100, height: 800, contentHeight: 1400)
        #expect(sample == SessionRules.ScrollSample(offsetY: 0, height: 700, contentHeight: 1400))
    }

    @Test func aCrashReportCountsWhenItEndedAfterThePreviousSessionStarted() {
        #expect(SessionRules.crashIsFromPreviousRun(periodEndMs: 2000, previousStartedAt: 1000))
        #expect(SessionRules.crashIsFromPreviousRun(periodEndMs: 1000, previousStartedAt: 1000))
        #expect(!SessionRules.crashIsFromPreviousRun(periodEndMs: 999, previousStartedAt: 1000))
        #expect(!SessionRules.crashIsFromPreviousRun(periodEndMs: 2000, previousStartedAt: nil))
    }

    @Test func deviceValuesAreNormalized() {
        #expect(SessionRules.appVersion("2.4.1") == "2.4.1")
        #expect(SessionRules.appVersion("2.4") == "2.4")
        #expect(SessionRules.appVersion("2.4.1-beta") == "0.0")
        #expect(SessionRules.appVersion(nil) == "0.0")
        #expect(SessionRules.build(String(repeating: "9", count: 40)).count == 32)
        #expect(SessionRules.build(nil) == "0")
        #expect(SessionRules.lang(code: "zh", script: "Hant") == "zh-Hant")
        #expect(SessionRules.lang(code: "ja", script: "Jpan") == "ja")
        #expect(SessionRules.lang(code: nil, script: nil) == "en")
        #expect(SessionRules.region("jp") == "JP")
        #expect(SessionRules.region("419") == "419")
        #expect(SessionRules.region("ABCD") == "ZZ")
        #expect(SessionRules.region(nil) == "ZZ")
        #expect(SessionRules.modelIdentifier(simulated: "iPhone17,1", machine: "arm64") == "iPhone17,1")
        #expect(SessionRules.modelIdentifier(simulated: nil, machine: "") == "unknown")
        #expect(SessionRules.modelIdentifier(simulated: nil, machine: "iPhone16,2") == "iPhone16,2")
    }
}

struct ReplayRulesTests {
    @Test func pauseReasonsInOrder() {
        #expect(SessionRules.replayPause(thermal: .critical, batteryUnplugged: true, batteryLevel: 0.1) == .thermal)
        #expect(SessionRules.replayPause(thermal: .serious, batteryUnplugged: true, batteryLevel: 0.1) == .thermal)
        #expect(SessionRules.replayPause(thermal: .fair, batteryUnplugged: true, batteryLevel: 0.19) == .battery)
        #expect(SessionRules.replayPause(thermal: .fair, batteryUnplugged: false, batteryLevel: 0.1) == nil)
        #expect(SessionRules.replayPause(thermal: .nominal, batteryUnplugged: true, batteryLevel: -1) == nil)
        #expect(SessionRules.replayPause(thermal: .nominal, batteryUnplugged: true, batteryLevel: 0.2) == nil)
    }

    @Test func network() {
        #expect(SessionRules.replayNetwork(satisfied: false, expensive: false, constrained: false) == .offline)
        #expect(SessionRules.replayNetwork(satisfied: true, expensive: true, constrained: false) == .metered)
        #expect(SessionRules.replayNetwork(satisfied: true, expensive: false, constrained: true) == .metered)
        #expect(SessionRules.replayNetwork(satisfied: true, expensive: false, constrained: false) == .unmetered)
    }

    @Test func framesAreDrawnAtMost390PixelsWide() {
        #expect(SessionRules.frameSize(width: 390, height: 844) == SessionFrameSize(scale: 1, w: 390, h: 844))
        let max = SessionRules.frameSize(width: 440, height: 956)
        #expect(max?.w == 390 && max?.h == 847)
        let ipad = SessionRules.frameSize(width: 1024, height: 1366)
        #expect(ipad?.w == 390 && ipad?.h == 520)
        #expect(SessionRules.frameSize(width: 0, height: 844) == nil)
    }

    @Test func fingerprintIsFourBitsACell() {
        #expect(SessionRules.fingerprint(gray: [0, 0x1f, 0xf0, 0xff]) == "01ff")
    }

    @Test func passwordFields() {
        #expect(SessionRules.isPasswordField(secureEntry: true, passwordContent: false))
        #expect(SessionRules.isPasswordField(secureEntry: false, passwordContent: true))
        #expect(!SessionRules.isPasswordField(secureEntry: false, passwordContent: false))
    }
}

struct ReplayScheduleTests {
    @Test func withNothingHappeningAFrameComesEveryInterval() {
        let schedule = ScheduleBox()
        #expect(!schedule.take(1999))
        #expect(schedule.take(2000))
        #expect(!schedule.take(3999))
        #expect(schedule.take(4000))
    }

    @Test func aTapBringsAFrameHalfASecondLaterEvenInsideTheInterval() {
        let schedule = ScheduleBox()
        #expect(schedule.take(10_000))
        schedule.tapped(nowMs: 10_100)
        #expect(!schedule.take(10_500))
        #expect(schedule.take(10_600))
        schedule.tapped(nowMs: 10_650)
        #expect(!schedule.take(11_100))
        #expect(schedule.take(11_150))
    }

    @Test func aTriggerWaitsForTheEventGapAfterTheLastFrame() {
        let schedule = ScheduleBox()
        #expect(schedule.take(10_000))
        schedule.screen("home", nowMs: 10_000)
        #expect(!schedule.take(10_300, eventGapMs: 1000))
        #expect(schedule.take(11_000, eventGapMs: 1000))
    }

    @Test func aNewScreenWaitsUntilItsTransitionEndsButNotLongerThanASecond() {
        let schedule = ScheduleBox()
        #expect(schedule.take(10_000))
        schedule.screen("detail", nowMs: 20_000)
        #expect(!schedule.take(20_300, transitioning: true, intervalMs: 60_000))
        #expect(schedule.take(20_450, intervalMs: 60_000))
        schedule.screen("sheet", nowMs: 30_000)
        #expect(!schedule.take(31_200, transitioning: true, intervalMs: 60_000))
        #expect(schedule.take(31_300, transitioning: true, intervalMs: 60_000))
    }

    @Test func aNewScreenComesAfterThreeTenths() {
        let schedule = ScheduleBox()
        #expect(schedule.take(10_000))
        schedule.screen("home", nowMs: 20_000)
        #expect(!schedule.take(20_200, intervalMs: 60_000))
        #expect(schedule.take(20_300, intervalMs: 60_000))
        schedule.screen("home", nowMs: 30_000)
        #expect(schedule.dueAt == 0)
    }

    @Test func noFrameWhileAFingerIsDownScrollingOrEncoding() {
        let schedule = ScheduleBox()
        schedule.touch(down: true)
        #expect(!schedule.take(5000, intervalMs: 60_000))
        schedule.touch(down: false)
        schedule.touch(down: false)
        #expect(schedule.touches == 0)
        #expect(!schedule.take(5000, encoding: true, intervalMs: 60_000))
        #expect(!schedule.take(5000, scrolling: true, intervalMs: 60_000))
        #expect(!schedule.take(5000, intervalMs: 60_000))
        #expect(schedule.take(5200, intervalMs: 60_000))
    }

    @Test func theEndOfAScrollBringsAFrameAfterTwoTenths() {
        let schedule = ScheduleBox()
        #expect(schedule.take(2000))
        #expect(!schedule.take(9000, scrolling: true, intervalMs: 60_000))
        #expect(!schedule.take(9100, intervalMs: 60_000))
        #expect(schedule.take(9300, intervalMs: 60_000))
    }

    @Test func comingBackToTheFrontForgetsTouchesAndScrolls() {
        let schedule = ScheduleBox()
        schedule.touch(down: true)
        _ = schedule.take(1000, scrolling: true)
        schedule.enteredForeground(nowMs: 50_000)
        #expect(schedule.touches == 0 && !schedule.wasScrolling)
        #expect(schedule.take(50_300, intervalMs: 60_000))
    }

    @Test func aNewSessionIsToldOnce() {
        let schedule = ScheduleBox()
        #expect(schedule.sessionChanged(to: "a"))
        #expect(!schedule.sessionChanged(to: "a"))
        #expect(schedule.sessionChanged(to: nil))
    }
}

final class ScheduleBox {
    var schedule = SessionReplaySchedule()
    var dueAt: Int { schedule.dueAt }
    var touches: Int { schedule.touches }
    var wasScrolling: Bool { schedule.wasScrolling }
    func touch(down: Bool) { schedule.touch(down: down) }
    func tapped(nowMs: Int) { schedule.tapped(nowMs: nowMs) }
    func enteredForeground(nowMs: Int) { schedule.enteredForeground(nowMs: nowMs) }
    func screen(_ name: String?, nowMs: Int) { schedule.screen(name, nowMs: nowMs) }
    func sessionChanged(to id: String?) -> Bool { schedule.sessionChanged(to: id) }
    func take(_ nowMs: Int, scrolling: Bool = false, transitioning: Bool = false, encoding: Bool = false, intervalMs: Int = 2000, eventGapMs: Int = 300) -> Bool {
        schedule.shouldTake(nowMs: nowMs, scrolling: scrolling, transitioning: transitioning, encoding: encoding, intervalMs: intervalMs, eventGapMs: eventGapMs)
    }
}
