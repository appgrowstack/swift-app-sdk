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
    var presentation: RemoteScreenPresentation?
    var run: RemoteScreenRun?
    var key: RemoteScreenHeldKey?
    var pending: PaywallStepEnd?
    let removal: ScreenRemoval
    var waiters: [CheckedContinuation<PaywallStepEnd, Never>] = []

    #if canImport(UIKit)
    init(id: Int, controller: UIViewController, run: RemoteScreenRun?, key: RemoteScreenHeldKey?, removal: ScreenRemoval) {
        self.id = id
        self.controller = controller
        self.run = run
        self.key = key
        self.removal = removal
    }
    #else
    init(id: Int) {
        self.id = id
        self.removal = ScreenRemoval()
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

    public func leaveStep(_ handle: PaywallStepHandle) async {
        guard let index = paywallOrder.firstIndex(of: handle.id) else { return }
        for id in paywallOrder[index...] { paywallSteps[id]?.run?.leaveWithThePerson() }
        await closeStep(handle)
    }

    public func leftWithThePerson(_ handle: PaywallStepHandle) -> Bool {
        paywallSteps[handle.id]?.run?.leftWithThePerson ?? false
    }

    public func interruptSteps(_ end: PaywallStepEnd) {
        guard let top = paywallOrder.last.flatMap({ paywallSteps[$0] }) else { return }
        top.end(end)
    }

    public func endStep(_ handle: PaywallStepHandle) -> CampaignPaywallClose? {
        paywallSteps[handle.id]?.run?.endStep()
    }

    public func openStep(_ request: RemoteScreenRequest, registeredAtMs: Int?,
                         presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle? {
        #if canImport(UIKit)
        let registered = registeredAtMs ?? clock.nowMs()
        guard let (run, surface, key, render, miss) = await readyRun(request, registeredAtMs: registered, presented: presented) else { return nil }
        guard let presenter = await settledPresenter(), !isOutdated(run.request), !isAnyStepRemoved else {
            giveBack(run, key: key)
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: miss, fallbackReason: .noPresenter))
            return nil
        }
        let controller = RemoteScreenViewController(run: run, webView: surface.webView, contentReady: true, closeButton: request.showsCloseButton)
        let step = addStep(controller: controller, goneWatch: controller.goneWatch, run: run, key: key)
        watch(step, controller.goneWatch) { step in step.run?.screenWasRemoved() }
        let showing = RemoteScreenShowing(screen: run.request.screen.id, render: render, miss: miss, report: presented)
        let isShown = await showing.present(clock: clock) {
            guard await present(step, from: presenter) else { return false }
            reveal(run, registeredAtMs: registered)
            return true
        }
        guard isShown else {
            if drop(step) { giveBack(run, key: key) }
            return nil
        }
        return PaywallStepHandle(step.id, removal: step.removal)
        #else
        presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: .notPrepared, fallbackReason: .noPresenter))
        return nil
        #endif
    }

    public func replaceStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest,
                            presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async -> PaywallStepHandle? {
        #if canImport(UIKit)
        guard let step = paywallSteps[handle.id], !step.removal.wasRemoved, let controller = step.controller as? RemoteScreenViewController else { return nil }
        controller.goneWatch.stopUnlessPresented(controller)
        let registered = clock.nowMs()
        guard let (run, surface, key, render, miss) = await readyRun(request, registeredAtMs: registered, presented: presented) else { return nil }
        guard !step.removal.wasRemoved else {
            giveBack(run, key: key)
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: miss, fallbackReason: .noPresenter))
            return nil
        }
        let showing = RemoteScreenShowing(screen: run.request.screen.id, render: render, miss: miss, report: presented)
        let isShown = await showing.present(clock: clock) {
            if let old = step.run, let oldKey = step.key {
                old.onStepEnd = nil
                old.onGone = nil
                old.onRemoved = nil
                if oldKey != key { giveBack(old, key: oldKey) }
            }
            step.run = run
            step.key = key
            step.pending = nil
            wire(run, to: step)
            controller.swap(run: run, webView: surface.webView, closeButton: request.showsCloseButton)
            if controller.presentingViewController == nil {
                guard let presenter = await settledPresenter(), await present(step, from: presenter) else { return false }
            }
            reveal(run, registeredAtMs: registered)
            return true
        }
        return isShown ? handle : nil
        #else
        return nil
        #endif
    }

    public func reopenStep(_ handle: PaywallStepHandle, with request: RemoteScreenRequest) async -> Bool {
        #if canImport(UIKit)
        guard let step = paywallSteps[handle.id], !step.removal.wasRemoved, let run = step.run, !isOutdated(run.request),
              let controller = step.controller as? RemoteScreenViewController else { return false }
        controller.goneWatch.stopUnlessPresented(controller)
        step.pending = nil
        run.retarget(request)
        if run.phase == .closed {
            run.reset()
            guard await run.waitReady(untilMs: clock.nowMs() + RemoteScreenHostRules.readyTimeoutMs) else { return false }
            reveal(run, registeredAtMs: clock.nowMs())
        }
        guard !step.removal.wasRemoved else { return false }
        run.update(facts: request.facts, packages: run.packages)
        controller.setCloseButton(request.showsCloseButton)
        if controller.presentingViewController == nil {
            guard let presenter = await settledPresenter() else { return false }
            return await present(step, from: presenter)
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
        for step in removed {
            paywallSteps[step.id] = nil
            _ = step.run?.endStep()
        }
        let presentations = removed.compactMap(\.presentation)
        for presentation in presentations { _ = await presentation.appeared(clock: clock) }
        await presentations.first { $0.isUp }?.close(animated: true, clock: clock)
        for step in removed {
            step.end(.closed(.action))
            if let run = step.run, let key = step.key {
                run.onStepEnd = nil
                run.onGone = nil
                run.onRemoved = nil
                giveBack(run, key: key)
            }
        }
        #endif
    }

    public func openMinimal(_ model: MinimalPaywallModel) async -> PaywallStepHandle? {
        #if canImport(UIKit)
        guard let presenter = await settledPresenter() else { return nil }
        let controller = MinimalPaywallViewController(rootView: MinimalPaywall(model: model))
        controller.coverKeepingPresenter()
        controller.isModalInPresentation = true
        let step = addStep(controller: controller, goneWatch: controller.goneWatch, run: nil, key: nil)
        watch(step, controller.goneWatch) { _ in model.screenWasRemoved() }
        model.onEnd = { [weak step] end in step?.end(end) }
        guard await present(step, from: presenter) else {
            _ = drop(step)
            return nil
        }
        Task { await model.load() }
        return PaywallStepHandle(step.id, removal: step.removal)
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    private func readyRun(_ request: RemoteScreenRequest, registeredAtMs: Int, presented: @escaping @MainActor (RemoteScreenPresented) -> Void) async
        -> (RemoteScreenRun, RemoteScreenWebSurface, RemoteScreenHeldKey, RemoteScreenRender, RemoteScreenHeldMiss)? {
        let key = key(request)
        let lent = await lend(request, registeredAtMs: registeredAtMs, size: presentedSize())
        guard let run = lent.run, let surface = run.surface as? RemoteScreenWebSurface else {
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: lent.miss,
                                            fallbackReason: building[key] == nil ? .failed : .notReady))
            return nil
        }
        let ready = run.isReady ? true : await run.waitReady(untilMs: clock.nowMs() + RemoteScreenHostRules.readyTimeoutMs)
        guard ready, !isOutdated(run.request) else {
            giveBack(run, key: key)
            presented(RemoteScreenPresented(screen: request.screen.id, render: .fallback, miss: lent.miss, fallbackReason: .notReady))
            return nil
        }
        return (run, surface, key, lent.render, lent.miss)
    }

    private var isAnyStepRemoved: Bool {
        paywallOrder.contains { paywallSteps[$0]?.removal.wasRemoved == true }
    }

    private func present(_ step: RemoteScreenPaywallStep, from presenter: UIViewController) async -> Bool {
        let presentation = RemoteScreenPresentation.present(step.controller, from: presenter)
        step.presentation = presentation
        return await presentation.appeared(clock: clock)
    }

    private func drop(_ step: RemoteScreenPaywallStep) -> Bool {
        guard paywallSteps.removeValue(forKey: step.id) != nil else { return false }
        paywallOrder.removeAll { $0 == step.id }
        step.run?.onStepEnd = nil
        step.run?.onGone = nil
        step.run?.onRemoved = nil
        return true
    }

    private func addStep(controller: UIViewController, goneWatch: RemoteScreenGoneWatch, run: RemoteScreenRun?,
                         key: RemoteScreenHeldKey?) -> RemoteScreenPaywallStep {
        nextPaywallStep += 1
        let step = RemoteScreenPaywallStep(id: nextPaywallStep, controller: controller, run: run, key: key,
                                           removal: ScreenRemoval { [weak controller, weak goneWatch] in
                                               controller.map { goneWatch?.hasLeft($0) == true } ?? false
                                           })
        paywallSteps[step.id] = step
        paywallOrder.append(step.id)
        if let run { wire(run, to: step) }
        return step
    }

    private func watch(_ step: RemoteScreenPaywallStep, _ goneWatch: RemoteScreenGoneWatch, removed: @escaping @MainActor (RemoteScreenPaywallStep) -> Void) {
        goneWatch.onGone = { [weak self, weak step] in
            guard let self, let step, self.paywallSteps[step.id] === step else { return }
            step.removal.mark()
            removed(step)
        }
    }

    private func wire(_ run: RemoteScreenRun, to step: RemoteScreenPaywallStep) {
        run.onEnd = nil
        run.onStepEnd = { [weak step] end in step?.end(PaywallStepEnd(end)) }
        run.onGone = { [weak step] in step?.end(.closed(.action)) }
        run.onRemoved = { [weak step] in step?.end(.closed(.action)) }
    }

    private func reveal(_ run: RemoteScreenRun, registeredAtMs: Int) {
        run.reveal(registeredAtMs: registeredAtMs)
        run.markShown()
    }
    #endif
}
