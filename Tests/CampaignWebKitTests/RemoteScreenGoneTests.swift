#if canImport(UIKit)
import CampaignCore
import CampaignTesting
@testable import CampaignWebKit
import Foundation
import RulesCore
import Testing
import UIKit

private let page = Data("<html>notice</html>".utf8)
private let sha = RemoteScreenBundles.sha256(page)
private let origin = RemoteScreenOrigin(isMainFrame: true, scheme: RemoteScreenOrigin.scheme, host: sha)

@MainActor
private final class Showing {
    var result: RemoteScreenResult?
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct RemoteScreenGoneTests {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    private let root = UIViewController()
    private let host: RemoteScreenHost
    private let removal = ScreenRemoval()
    private var request = RemoteScreenRequest(screen: RemoteScreenSpec(id: "notice", sha256: sha, kind: .sheet, minHost: ["ios": "0.1.0"]),
                                              placement: "home_opened")

    init() {
        let bundles = RemoteScreenBundles(fetcher: FakeRemoteScreenBundleFetcher([:]), store: MemoryRemoteScreenBundleStore([sha: page]))
        host = RemoteScreenHost(bundles: bundles, purchasing: nil, record: { _ in })
        request.removal = removal
        host.window = { [window] in window }
        window.rootViewController = root
        window.makeKeyAndVisible()
    }

    private func until(_ condition: () -> Bool) async {
        while !condition(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func openStep() async throws -> (PaywallStepHandle, RemoteScreenViewController) {
        let run = try #require(await host.lend(request, registeredAtMs: 0, size: window.bounds.size).run)
        run.receive(#"{"id":1,"method":"ready"}"#, from: origin)
        host.giveBack(run, key: host.key(request))
        let handle = try #require(await host.openStep(request, registeredAtMs: nil) { _ in })
        let screen = try #require(host.paywallSteps[handle.id]?.controller as? RemoteScreenViewController)
        window.addSubview(screen.view)
        screen.viewIsAppearing(false)
        return (handle, screen)
    }

    private func show() async throws -> (Showing, RemoteScreenViewController) {
        let run = try #require(await host.lend(request, registeredAtMs: 0, size: window.bounds.size).run)
        run.receive(#"{"id":1,"method":"ready"}"#, from: origin)
        host.giveBack(run, key: host.key(request))
        let showing = Showing()
        Task { showing.result = await host.present(request) }
        await until { root.presentedViewController != nil }
        let screen = try #require(root.presentedViewController as? RemoteScreenViewController)
        window.addSubview(screen.view)
        screen.viewIsAppearing(false)
        return (showing, screen)
    }

    @Test func aScreenRemovedByTheAppReturnsClosed() async throws {
        let (showing, screen) = try await show()
        window.rootViewController = UIViewController()
        screen.viewDidDisappear(false)
        await until { showing.result != nil }
        #expect(showing.result == .closed)
        #expect(removal.wasRemoved)
        #expect(host.lastCloseHow == nil && host.lastPaywallClose == nil)
        #expect(host.presenting == nil)
    }

    @Test(arguments: [true, false]) func aStepClosedByHandAndUsedAgainStays(_ isReplaced: Bool) async throws {
        let (handle, screen) = try await openStep()
        window.rootViewController = UIViewController()
        screen.viewDidDisappear(false)
        screen.presentationControllerDidDismiss(try #require(screen.presentationController))
        #expect(await host.waitStep(handle) == .closed(.swipe))
        #expect(handle.removal?.wasRemoved == false)
        if isReplaced {
            Task { await host.replaceStep(handle, with: request) { _ in } }
        } else {
            Task { await host.reopenStep(handle, with: request) }
        }
        try await Task.sleep(for: .milliseconds(350))
        #expect(handle.removal?.wasRemoved == false)
        #expect(host.paywallSteps[handle.id]?.pending == nil)
    }

    @Test func aStepRemovedByTheAppIsNotUsedAgain() async throws {
        let (handle, screen) = try await openStep()
        window.rootViewController = UIViewController()
        screen.viewDidDisappear(false)
        #expect(handle.removal?.wasRemoved == true)
        #expect(await host.waitStep(handle) == .closed(.action))
        #expect(host.endStep(handle) == nil)
        #expect(await !host.reopenStep(handle, with: request))
        #expect(await host.replaceStep(handle, with: request) { _ in } == nil)
        #expect(await host.openStep(request, registeredAtMs: nil) { _ in } == nil)
    }

    @Test func aScreenOnlyCoveredByAnotherStays() async throws {
        let (showing, screen) = try await show()
        screen.viewDidDisappear(false)
        try await Task.sleep(for: .milliseconds(350))
        #expect(showing.result == nil)
        screen.viewIsAppearing(false)
        host.presenting?.nativeClose(.closeButton)
        await until { showing.result != nil }
        #expect(host.lastCloseHow == .closeButton)
    }
}
#endif
