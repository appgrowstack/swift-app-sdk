import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public protocol NotificationPermission: Sendable {
    func authorization() async -> NotificationAuthorization
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
}

public struct SystemNotificationPermission: NotificationPermission {

    public init() {}

    public func authorization() async -> NotificationAuthorization {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return NotificationAuthorization(status)
    }

    public func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: options)
    }
}

@MainActor
public protocol RemoteNotificationRegistering: AnyObject {
    func registerForRemoteNotifications()
}

#if canImport(UIKit)
extension UIApplication: RemoteNotificationRegistering {}
#elseif canImport(AppKit)
extension NSApplication: RemoteNotificationRegistering {}
#endif

extension NotificationRegistration {
    static var systemApplication: any RemoteNotificationRegistering {
        #if canImport(UIKit)
        UIApplication.shared
        #elseif canImport(AppKit)
        NSApplication.shared
        #endif
    }
}
