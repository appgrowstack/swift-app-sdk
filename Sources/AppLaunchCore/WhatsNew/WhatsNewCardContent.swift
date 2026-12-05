import Foundation

public struct WhatsNewCardContent: Hashable, Sendable, Decodable {
    public let headline: String
    public let body: String
    public let image: WhatsNewImage?
    public let primaryLabel: String?

    public init(headline: String, body: String, image: WhatsNewImage? = nil, primaryLabel: String? = nil) {
        self.headline = headline
        self.body = body
        self.image = image
        self.primaryLabel = primaryLabel
    }
}

public enum WhatsNewImage: Hashable, Sendable, Decodable {
    case asset(String)
    case url(URL, width: Int, height: Int)

    enum CodingKeys: String, CodingKey { case asset, url, width, height }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let name = try container.decodeIfPresent(String.self, forKey: .asset) {
            self = .asset(name)
        } else {
            self = .url(try container.decode(URL.self, forKey: .url),
                        width: try container.decode(Int.self, forKey: .width),
                        height: try container.decode(Int.self, forKey: .height))
        }
    }

    public var aspectRatio: Double? {
        guard case let .url(_, width, height) = self, width > 0, height > 0 else { return nil }
        return Double(width) / Double(height)
    }
}
