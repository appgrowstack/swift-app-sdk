#if canImport(UIKit)
import UIKit

extension UIViewController {
    func coverKeepingPresenter() {
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }
}
#endif
