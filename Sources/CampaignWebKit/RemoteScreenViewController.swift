#if canImport(UIKit)
import CampaignCore
import UIKit
import WebKit

@MainActor
final class RemoteScreenViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private(set) var run: RemoteScreenRun
    let goneWatch = RemoteScreenGoneWatch()
    private var webView: WKWebView
    private let closeButton = UIButton(type: .system)
    private var contentReady: Bool
    private var closeButtonShown: Bool

    init(run: RemoteScreenRun, webView: WKWebView, contentReady: Bool, closeButton: Bool = true) {
        self.run = run
        self.webView = webView
        self.contentReady = contentReady
        self.closeButtonShown = closeButton
        super.init(nibName: nil, bundle: nil)
        let spec = run.request.screen
        switch RemoteScreenModalStyle(spec) {
        case .largeSheet:
            modalPresentationStyle = .pageSheet
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = spec.swipeToClose
        case .fullScreen:
            coverKeepingPresenter()
        case .resizableSheet:
            modalPresentationStyle = .pageSheet
            sheetPresentationController?.detents = [.medium(), .large()]
            sheetPresentationController?.prefersGrabberVisible = spec.swipeToClose
        case .mediumFormSheet:
            modalPresentationStyle = .formSheet
            sheetPresentationController?.detents = [.medium()]
        case .pageSheet:
            modalPresentationStyle = .pageSheet
        }
        isModalInPresentation = !spec.swipeToClose || !closeButton
        presentationController?.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        webView.alpha = contentReady ? 1 : 0
        pin(webView)
        var configuration = UIButton.Configuration.filled()
        configuration.image = UIImage(systemName: "xmark")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        configuration.baseForegroundColor = .white
        configuration.baseBackgroundColor = UIColor.black.withAlphaComponent(0.35)
        configuration.cornerStyle = .capsule
        configuration.background.backgroundInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        configuration.contentInsets = .zero
        closeButton.configuration = configuration
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addAction(UIAction { [weak self] _ in self?.closeTapped() }, for: .primaryActionTriggered)
        closeButton.isHidden = !closeButtonShown
        view.addSubview(closeButton)
        let besideWindowControls = layoutGuideBesideWindowControls()
        NSLayoutConstraint.activate([
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            run.closeCorner == .topLeft
                ? closeButton.leftAnchor.constraint(equalTo: besideWindowControls.leftAnchor, constant: 4)
                : closeButton.rightAnchor.constraint(equalTo: besideWindowControls.rightAnchor, constant: -4),
        ])
    }

    private func layoutGuideBesideWindowControls() -> UILayoutGuide {
        guard #available(iOS 26, *) else { return view.safeAreaLayoutGuide }
        return view.layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        goneWatch.appearing(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        goneWatch.disappeared(self)
    }

    private func pin(_ webView: WKWebView) {
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(webView, at: 0)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    func setCloseButton(_ shown: Bool) {
        closeButtonShown = shown
        closeButton.isEnabled = true
        closeButton.isHidden = !shown
        isModalInPresentation = !run.request.screen.swipeToClose || !shown
    }

    func swap(run: RemoteScreenRun, webView next: WKWebView, closeButton shown: Bool) {
        let previous = webView
        self.run = run
        webView = next
        contentReady = true
        next.alpha = 1
        if isViewLoaded {
            UIView.transition(with: view, duration: 0.25, options: [.transitionCrossDissolve, .allowAnimatedContent]) {
                previous.removeFromSuperview()
                self.pin(next)
            }
        }
        setCloseButton(shown)
    }

    func showContent() {
        guard !contentReady else { return }
        contentReady = true
        guard isViewLoaded else { return }
        UIView.animate(withDuration: 0.15) { self.webView.alpha = 1 }
    }

    private func closeTapped() {
        closeButton.isEnabled = false
        run.nativeClose(.closeButton)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        goneWatch.closedByHand()
        run.nativeClose(.swipe)
    }
}
#endif
