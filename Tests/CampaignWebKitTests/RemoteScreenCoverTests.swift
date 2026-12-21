#if canImport(UIKit)
@testable import CampaignWebKit
import Testing
import UIKit

@MainActor
struct RemoteScreenCoverTests {
    @Test func aCoverKeepsTheAppsScreenInItsWindow() {
        let controller = UIViewController()
        controller.coverKeepingPresenter()
        #expect(controller.modalPresentationStyle == .overFullScreen)
        #expect(controller.modalPresentationCapturesStatusBarAppearance)
    }
}
#endif
