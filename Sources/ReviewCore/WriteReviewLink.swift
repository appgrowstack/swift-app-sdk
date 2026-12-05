import Foundation

public struct AppStoreID: Hashable, Sendable, Codable, CustomStringConvertible {

    public let rawValue: String

    public init?(_ text: String) {
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        rawValue = text
    }

    public var description: String { rawValue }
}

public enum WriteReviewLink {

    public static func url(for id: AppStoreID) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "apps.apple.com"
        components.path = "/app/id\(id.rawValue)"
        components.queryItems = [URLQueryItem(name: "action", value: "write-review")]
        return components.url!
    }
}
