import CampaignCore
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class RemoteScreenPresentation {
    nonisolated static let waitMs = 1500
    nonisolated static let checkEveryMs = 50
    nonisolated static let attempts = 3

    private enum Attachment { case awaited, seen, refused }

    private let isAttached: @MainActor () -> Bool
    private let isLeaving: @MainActor () -> Bool
    private let isMoving: @MainActor () -> Bool
    private let isCovered: @MainActor () -> Bool
    private let dismiss: @MainActor (Bool, @escaping @MainActor () -> Void) -> Void
    private var attachment = Attachment.awaited
    private var hasAppeared = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var isClosing = false

    init(isAttached: @escaping @MainActor () -> Bool, isLeaving: @escaping @MainActor () -> Bool, isMoving: @escaping @MainActor () -> Bool,
         isCovered: @escaping @MainActor () -> Bool = { false },
         dismiss: @escaping @MainActor (Bool, @escaping @MainActor () -> Void) -> Void) {
        self.isAttached = isAttached
        self.isLeaving = isLeaving
        self.isMoving = isMoving
        self.isCovered = isCovered
        self.dismiss = dismiss
    }

    var isUp: Bool { isAttached() && !isLeaving() }

    var isAwaited: Bool {
        if attachment == .awaited, isAttached() { attachment = .seen }
        return attachment == .awaited
    }

    func appear() {
        attachment = .seen
        hasAppeared = true
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume() }
    }

    func appearUnlessRefused() -> Bool {
        guard attachment != .refused else {
            if isUp, !isCovered() { dismiss(false) {} }
            return false
        }
        appear()
        return true
    }

    func attached(clock: any RemoteScreenClock) async -> Bool {
        await poll(clock) { self.isAwaited }
        if isAwaited { attachment = .refused }
        return attachment == .seen
    }

    func appeared(clock: any RemoteScreenClock) async -> Bool {
        guard await attached(clock: clock) else { return false }
        guard !hasAppeared else { return true }
        let limit = Task { [weak self] in
            await clock.sleep(ms: Self.waitMs)
            guard !Task.isCancelled else { return }
            self?.appear()
        }
        await withCheckedContinuation { waiters.append($0) }
        limit.cancel()
        return true
    }

    func close(animated: Bool, clock: any RemoteScreenClock) async {
        isClosing = true
        guard await appeared(clock: clock) else { return }
        for _ in 0..<Self.attempts where isUp {
            await poll(clock, while: isMoving)
            guard isUp else { return }
            await BoundedWait.finished(within: Self.waitMs, clock: clock) {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    self.dismiss(animated) { continuation.resume() }
                }
            }
        }
    }

    private func poll(_ clock: any RemoteScreenClock, while isWaiting: @escaping @MainActor () -> Bool) async {
        guard isWaiting() else { return }
        let polling = Task { @MainActor in
            let started = clock.nowMs()
            while isWaiting(), clock.nowMs() - started < Self.waitMs { await clock.sleep(ms: Self.checkEveryMs) }
        }
        await polling.value
    }
}

#if canImport(UIKit)
extension RemoteScreenPresentation {
    static func present(_ controller: UIViewController, from presenter: UIViewController,
                        appeared: @escaping @MainActor () -> Void = {}) -> RemoteScreenPresentation {
        let presentation = RemoteScreenPresentation(
            isAttached: { [weak controller] in controller?.presentingViewController != nil },
            isLeaving: { [weak controller] in controller?.isBeingDismissed == true },
            isMoving: { [weak controller] in controller.map(isAppearing(from:)) ?? false },
            isCovered: { [weak controller] in controller?.presentedViewController != nil },
            dismiss: { [weak controller] animated, finish in
                guard let presenting = controller?.presentingViewController else { return finish() }
                presenting.dismiss(animated: animated, completion: finish)
            })
        presenter.present(controller, animated: true) {
            if presentation.appearUnlessRefused() { appeared() }
        }
        return presentation
    }

    private static func isAppearing(from controller: UIViewController) -> Bool {
        var next: UIViewController? = controller
        while let shown = next {
            if shown.isBeingPresented { return true }
            next = shown.presentedViewController
        }
        return false
    }
}
#endif
