import CampaignCore
import CampaignSwiftUI
import Foundation
import PurchasesCore
#if canImport(UIKit)
import SwiftUI
import UIKit
#endif

@MainActor
final class RemoteScreenPaywallStep {
    let id: Int
    #if canImport(UIKit)
    var controller: UIViewController
    #endif
    var run: RemoteScreenRun?
    var key: RemoteScreenHeldKey?
    var pending: PaywallStepEnd?
    var waiters: [CheckedContinuation<PaywallStepEnd, Never>] = []

    #if canImport(UIKit)
    init(id: Int, controller: UIViewController, run: RemoteScreenRun?, key: RemoteScreenHeldKey?) {
        self.id = id
        self.controller = controller
        self.run = run
        self.key = key
    }
    #else
    init(id: Int) {
        self.id = id
    }
    #endif

    func end(_ end: PaywallStepEnd) {
        guard !waiters.isEmpty else {
            pending = end
            return
        }
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume(returning: end) }
    }

    func wait() async -> PaywallStepEnd {
        if let pending {
            self.pending = nil
            return pending
        }
        return await withCheckedContinuation { waiters.append($0) }
    }
}

extension RemoteScreenHost: PaywallPresenting {
    public func seed(_ bundles: [String: Data]) async {
        self.bundles.seed(bundles)
    }

    public func waitStep(_ handle: PaywallStepHandle) async -> PaywallStepEnd {
        guard let step = paywallSteps[handle.id] else { return .closed(.action) }
        return await step.wait()
    }

    public func interruptSteps(_ end: PaywallStepEnd) {
        guard let top = paywallOrder.last.flatMap({ paywallSteps[$0] }) else { return }
        top.end(end)
    }

    public func paywallClose(_ handle: PaywallStepHandle) -> CampaignPaywallClose? {
        paywallSteps[handle.id]?.run?.paywallClose
    }

    public func openStep(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                         presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle? {
        #if canImport(UIKit)
        let registered = registeredAtMs ?? clock.nowMs()
        guard let (run, surface, key, render, miss) = await readyRun(request, registeredAtMs: registered, presented: presented) else { return nil }
        guard let presenter = await Self.settledPresenter() else {
            giveBack(run, key: key)
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: miss, fallbackReason: .noPresenter))
            return nil
        }
        let controller = RemoteScreenViewController(run: run, webView: surface.webView, contentReady: true, closeButton: request.showsCloseButton)
        let step = addStep(controller: controller, run: run, key: key)
        let presentAt = clock.nowMs()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            presenter.present(controller, animated: true) { continuation.resume() }
        }
        reveal(run, registeredAtMs: registered)
        presented(RemoteScreenPresented(screen: run.request.screen.id, render: render, miss: miss, readyAtMs: presentAt, presentAtMs: presentAt,
                                        presentedAtMs: clock.nowMs()))
        return PaywallStepHandle(step.id)
        #else
        presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: .notPrepared, fallbackReason: .noPresenter))
        return nil
        #endif
    }

    public func replaceStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest,
                            presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle? {
        #if canImport(UIKit)
        guard let step = paywallSteps[handle.id], let controller = step.controller as? RemoteScreenViewController else { return nil }
        let registered = clock.nowMs()
        guard let (run, surface, key, render, miss) = await readyRun(request, registeredAtMs: registered, presented: presented) else { return nil }
        if let old = step.run, let oldKey = step.key {
            old.onStepEnd = nil
            old.onGone = nil
            giveBack(old, key: oldKey)
        }
        step.run = run
        step.key = key
        step.pending = nil
        wire(run, to: step)
        controller.swap(run: run, webView: surface.webView, closeButton: request.showsCloseButton)
        if controller.presentingViewController == nil, let presenter = await Self.settledPresenter() {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                presenter.present(controller, animated: true) { continuation.resume() }
            }
        }
        reveal(run, registeredAtMs: registered)
        presented(RemoteScreenPresented(screen: run.request.screen.id, render: render, miss: miss, readyAtMs: registered, presentAtMs: registered,
                                        presentedAtMs: clock.nowMs()))
        return handle
        #else
        return nil
        #endif
    }

    public func reopenStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest) async -> Bool {
        #if canImport(UIKit)
        guard let step = paywallSteps[handle.id], let run = step.run, let controller = step.controller as? RemoteScreenViewController else { return false }
        step.pending = nil
        run.retarget(request)
        if run.phase == .closed {
            run.reset()
            guard await run.waitReady(untilMs: clock.nowMs() + RemoteScreenHostRules.readyTimeoutMs) else { return false }
            reveal(run, registeredAtMs: clock.nowMs())
        }
        run.update(facts: request.facts, packages: run.packages)
        controller.setCloseButton(request.showsCloseButton)
        if controller.presentingViewController == nil {
            guard let presenter = await Self.settledPresenter() else { return false }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                presenter.present(controller, animated: true) { continuation.resume() }
            }
        }
        return true
        #else
        return false
        #endif
    }

    public func closeStep(_ handle: PaywallStepHandle) async {
        #if canImport(UIKit)
        guard let index = paywallOrder.firstIndex(of: handle.id) else { return }
        let removed = paywallOrder[index...].compactMap { paywallSteps[$0] }
        paywallOrder.removeSubrange(index...)
        for step in removed { paywallSteps[step.id] = nil }
        if let bottom = removed.first?.controller, let presenting = bottom.presentingViewController, !bottom.isBeingDismissed {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                presenting.dismiss(animated: true) { continuation.resume() }
            }
        }
        for step in removed {
            step.end(.closed(.action))
            if let run = step.run, let key = step.key {
                run.onStepEnd = nil
                run.onGone = nil
                giveBack(run, key: key)
            }
        }
        #endif
    }

    public func openMinimal(_ model: MinimalPaywallModel) async -> PaywallStepHandle? {
        #if canImport(UIKit)
        guard let presenter = await Self.settledPresenter() else { return nil }
        let controller = UIHostingController(rootView: MinimalPaywall(model: model))
        controller.modalPresentationStyle = .fullScreen
        controller.isModalInPresentation = true
        let step = addStep(controller: controller, run: nil, key: nil)
        model.onEnd = { [weak step] end in step?.end(end) }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            presenter.present(controller, animated: true) { continuation.resume() }
        }
        Task { await model.load() }
        return PaywallStepHandle(step.id)
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    private func readyRun(_ request: RemoteScreenRequest, registeredAtMs: Int, presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async
        -> (RemoteScreenRun, RemoteScreenWebSurface, RemoteScreenHeldKey, RemoteScreenRender, RemoteScreenHeldMiss)? {
        let key = key(request)
        let lent = await lend(request, registeredAtMs: registeredAtMs, size: Self.presentedSize())
        guard let run = lent.run, let surface = run.surface as? RemoteScreenWebSurface else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: lent.miss, fallbackReason: .failed))
            return nil
        }
        let ready = run.isReady ? true : await run.waitReady(untilMs: clock.nowMs() + RemoteScreenHostRules.readyTimeoutMs)
        guard ready else {
            giveBack(run, key: key)
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: lent.miss, fallbackReason: .notReady))
            return nil
        }
        return (run, surface, key, lent.render, lent.miss)
    }

    private func addStep(controller: UIViewController, run: RemoteScreenRun?, key: RemoteScreenHeldKey?) -> RemoteScreenPaywallStep {
        nextPaywallStep += 1
        let step = RemoteScreenPaywallStep(id: nextPaywallStep, controller: controller, run: run, key: key)
        paywallSteps[step.id] = step
        paywallOrder.append(step.id)
        if let run { wire(run, to: step) }
        return step
    }

    private func wire(_ run: RemoteScreenRun, to step: RemoteScreenPaywallStep) {
        run.onEnd = nil
        run.onStepEnd = { [weak step] end in step?.end(PaywallStepEnd(end)) }
        run.onGone = { [weak step] in step?.end(.closed(.action)) }
    }

    private func reveal(_ run: RemoteScreenRun, registeredAtMs: Int) {
        run.reveal(registeredAtMs: registeredAtMs)
        run.markShown()
        onShown?(run.request)
    }
    #endif
}
