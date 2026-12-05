import AppGrowStackCore
import Foundation
import RemoteNotifications

public struct AppGrowStackNotificationOpenReporter: Sendable {
    let stack: AppGrowStack

    public struct Failure: Error, Equatable {
        public let status: Int

        public init(status: Int) { self.status = status }
    }

    public func report(sendID: String) async throws {
        var request = stack.request("POST", "/v1/notify/opened", sdk: NotificationsSDK.name, version: NotificationsSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["send_id": sendID])
        let (_, response) = try await stack.send(request)
        if AppGrowStackAnswer(status: response.statusCode) == .retryLater {
            throw Failure(status: response.statusCode)
        }
    }
}

extension AppGrowStack {
    public func notificationOpenReporter() -> AppGrowStackNotificationOpenReporter {
        AppGrowStackNotificationOpenReporter(stack: self)
    }
}
