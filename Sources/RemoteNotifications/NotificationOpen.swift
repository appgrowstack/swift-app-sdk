import UserNotifications

public struct PayloadKeys: Sendable, Equatable {
    public var sendId: String
    public var route: String

    public init(sendId: String, route: String) {
        self.sendId = sendId
        self.route = route
    }

    public static let standard = PayloadKeys(sendId: "send_id", route: "route")
}

public struct NotificationOpen: Sendable, Equatable {

    public var sendId: String?

    public var route: String?

    public var actionIdentifier: String

    public init(sendId: String?, route: String?, actionIdentifier: String) {
        self.sendId = sendId
        self.route = route
        self.actionIdentifier = actionIdentifier
    }

    public init(userInfo: [AnyHashable: Any], actionIdentifier: String, keys: PayloadKeys = .standard) {
        self.sendId = Self.string(userInfo[keys.sendId])
        self.route = Self.string(userInfo[keys.route])
        self.actionIdentifier = actionIdentifier
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let string as String: string.isEmpty ? nil : string
        case let int as Int: String(int)
        default: nil
        }
    }
}
