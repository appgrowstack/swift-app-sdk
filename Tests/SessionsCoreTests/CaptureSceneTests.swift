import Testing
@testable import SessionsCore

struct FakeScreen: SessionScreenNode {
    var hasNoCaptureMark = false
    var isAlert = false
    var shownChildren: [FakeScreen] = []
    var presentedScreens: [FakeScreen] = []
    var presented: FakeScreen? { presentedScreens.first }

    static let plain = FakeScreen()
    static let marked = FakeScreen(hasNoCaptureMark: true)
    static func stack(_ screens: FakeScreen...) -> FakeScreen { FakeScreen(shownChildren: screens) }
}

struct CaptureSceneTests {
    func reason(_ roots: [FakeScreen], appActive: Bool = true, screen: String? = nil, noCaptureScreens: Set<String> = []) -> SessionBlankReason? {
        SessionRules.blankReason(SessionRules.captureScene(roots: roots, appActive: appActive, screen: screen), noCaptureScreens: noCaptureScreens)
    }

    @Test func aPlainScreenIsTaken() {
        #expect(reason([.stack(.plain)]) == nil)
    }

    @Test func aMarkedScreenIsBlank() {
        #expect(reason([.stack(.marked)]) == .noCapture)
    }

    @Test func aScreenPushedOnAMarkedScreenIsBlank() {
        #expect(reason([.stack(.marked, .plain)]) == .noCapture)
        #expect(reason([.stack(.marked, .plain, .plain)]) == .noCapture)
    }

    @Test func aSheetPresentedFromAMarkedScreenIsBlank() {
        var marked = FakeScreen.marked
        marked.presentedScreens = [.plain]
        #expect(reason([.stack(marked)]) == .noCapture)
    }

    @Test func afterPoppingTheMarkedScreenFramesAreTakenAgain() {
        #expect(reason([.stack(.plain)]) == nil)
    }

    @Test func aMarkedTabThatIsNotSelectedDoesNotBlank() {
        let tabs = FakeScreen(shownChildren: [.stack(.plain)])
        #expect(reason([tabs]) == nil)
    }

    @Test func anAlertIsBlank() {
        let screen = FakeScreen(presentedScreens: [FakeScreen(isAlert: true)])
        #expect(reason([.stack(screen)]) == .noCapture)
    }

    @Test func theSystemOverTheAppIsUnsupported() {
        #expect(reason([.stack(.plain)], appActive: false) == .unsupported)
    }

    @Test func aScreenOfTheManifestIsBlank() {
        #expect(reason([.stack(.plain)], screen: "page_capture", noCaptureScreens: ["page_capture"]) == .noCapture)
        #expect(reason([.stack(.plain)], screen: "bookshelf", noCaptureScreens: ["page_capture"]) == nil)
    }

    @Test func blankReasonsAreTheSchemaValues() {
        #expect(SessionBlankReason.noCapture.rawValue == "no_capture")
        #expect(SessionBlankReason.maskingFailed.rawValue == "masking_failed")
    }

    @Test func maskModeIsMarkedOnly() throws {
        #expect(SessionMaskMode.marked.rawValue == "marked")
        #expect(SessionMaskMode(rawValue: "inputs") == nil)
        #expect(SessionMaskMode(rawValue: "text_and_images") == nil)
    }
}
