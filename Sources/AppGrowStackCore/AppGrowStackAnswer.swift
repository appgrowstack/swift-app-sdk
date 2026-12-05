import Foundation

public enum AppGrowStackAnswer: Sendable, Hashable {
    case accepted
    case retryLater
    case rejected

    public init(status: Int) {
        switch status {
        case 200 ..< 300: self = .accepted
        case 401, 403, 408, 429, 500...: self = .retryLater
        case 400 ..< 500: self = .rejected
        default: self = .retryLater
        }
    }
}
