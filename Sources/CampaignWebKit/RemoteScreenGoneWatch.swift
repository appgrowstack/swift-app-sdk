#if canImport(UIKit)
import CampaignSwiftUI
import SwiftUI
import UIKit

@MainActor
final class RemoteScreenGoneWatch {
    private static let checkEvery = Duration.milliseconds(100)

    var onGone: (@MainActor () -> Void)?
    private weak var window: UIWindow?
    private var watching: Task<Void, Never>?
    private var isClosedByHand = false

    func closedByHand() {
        isClosedByHand = true
        stop()
    }

    func stopUnlessPresented(_ controller: UIViewController) {
        guard !isPresented(controller) else { return }
        stop()
    }

    private func stop() {
        watching?.cancel()
        watching = nil
    }

    func hasLeft(_ controller: UIViewController) -> Bool {
        watching != nil && !isPresented(controller)
    }

    func appearing(_ controller: UIViewController) {
        stop()
        isClosedByHand = false
        window = controller.view.window
    }

    func disappeared(_ controller: UIViewController) {
        stop()
        guard !isClosedByHand else { return }
        watching = Task { @MainActor [self] in
            repeat {
                try? await Task.sleep(for: Self.checkEvery)
                guard !Task.isCancelled else { return }
            } while isPresented(controller)
            watching = nil
            onGone?()
        }
    }

    private func isPresented(_ controller: UIViewController) -> Bool {
        guard var bottom = controller.presentingViewController else { return false }
        while let next = bottom.presentingViewController { bottom = next }
        return window?.rootViewController === bottom
    }
}

final class MinimalPaywallViewController: UIHostingController<MinimalPaywall> {
    let goneWatch = RemoteScreenGoneWatch()

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        goneWatch.appearing(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        goneWatch.disappeared(self)
    }
}
#endif
