import UserNotifications

public enum NotificationAuthorization: String, Sendable, Codable, CaseIterable {
    case notDetermined = "not_determined"
    case denied
    case authorized
    case provisional
    case ephemeral

    public var allowsDelivery: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral: true
        case .notDetermined, .denied: false
        }
    }

    public init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        case .authorized: self = .authorized
        case .provisional: self = .provisional
        #if os(iOS)
        case .ephemeral: self = .ephemeral
        #endif
        @unknown default: self = .denied
        }
    }
}
