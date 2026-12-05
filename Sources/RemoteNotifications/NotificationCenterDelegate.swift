import Foundation
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

public final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {

    private let keys: PayloadKeys
    private let foregroundPresentation: UNNotificationPresentationOptions
    private let reportOpened: @Sendable (String) async throws -> Void
    private let onOpen: @MainActor @Sendable (NotificationOpen) -> Void
    private let onFailure: @MainActor @Sendable (any Error) -> Void
    private let pending: PendingOpens
    nonisolated(unsafe) private var activeObserver: (any NSObjectProtocol)?

    public static let defaultPendingLimit = 20

    public init(
        foregroundPresentation: UNNotificationPresentationOptions = [.banner, .list, .sound],
        keys: PayloadKeys = .standard,
        reportOpened: @escaping @Sendable (String) async throws -> Void,
        onFailure: @escaping @MainActor @Sendable (any Error) -> Void = { _ in },
        pendingOpens: any PendingOpenStore = UserDefaultsPendingOpenStore(),
        pendingLimit: Int = NotificationCenterDelegate.defaultPendingLimit,
        onOpen: @escaping @MainActor @Sendable (NotificationOpen) -> Void
    ) {
        self.foregroundPresentation = foregroundPresentation
        self.keys = keys
        self.reportOpened = reportOpened
        self.onFailure = onFailure
        self.pending = PendingOpens(store: pendingOpens, limit: pendingLimit)
        self.onOpen = onOpen
        super.init()
        #if canImport(UIKit) && !os(watchOS)
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.retryPendingOpens() }
        }
        #endif
    }

    deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    public var pendingSendIds: [String] { pending.sendIds }

    @MainActor
    public func retryPendingOpens() async {
        guard pending.beginRetry() else { return }
        defer { pending.endRetry() }
        for sendId in pending.sendIds {
            do {
                try await reportOpened(sendId)
                pending.remove(sendId)
            } catch {
                onFailure(error)
                return
            }
        }
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(foregroundPresentation)
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let open = NotificationOpen(
            userInfo: response.notification.request.content.userInfo,
            actionIdentifier: response.actionIdentifier,
            keys: keys
        )
        let completion = Completion(completionHandler)
        Task { @MainActor in
            guard let sendId = deliver(open) else { return completion() }
            completion()
            await report(sendId)
        }
    }

    @MainActor
    func deliver(_ open: NotificationOpen) -> String? {
        guard open.actionIdentifier != UNNotificationDismissActionIdentifier else { return nil }
        onOpen(open)
        return open.sendId
    }

    @MainActor
    func report(_ sendId: String) async {
        do {
            try await reportOpened(sendId)
        } catch {
            pending.add(sendId)
            onFailure(error)
            return
        }
        pending.remove(sendId)
        if !pending.sendIds.isEmpty { await retryPendingOpens() }
    }

    @MainActor
    func receive(_ open: NotificationOpen) async {
        guard let sendId = deliver(open) else { return }
        await report(sendId)
    }
}

private struct Completion: @unchecked Sendable {
    private let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    func callAsFunction() { body() }
}
