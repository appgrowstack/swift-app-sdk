import Foundation

public enum MediaFailureReason: String, Sendable, Hashable, Codable, CaseIterable {
    case unknownKey = "unknown_key"
    case noVariant = "no_variant"
    case downloadFailed = "download_failed"
    case hashMismatch = "hash_mismatch"
    case notEntitled = "not_entitled"
    case kindMismatch = "kind_mismatch"
}

public struct MediaFailure: Sendable, Hashable {
    public static let name = "media_failed"

    public let key: String
    public let reason: MediaFailureReason
    public let catalogVersion: Int

    public init(key: String, reason: MediaFailureReason, catalogVersion: Int) {
        self.key = key
        self.reason = reason
        self.catalogVersion = catalogVersion
    }

    public var name: String { Self.name }

    public var props: [String: String] {
        ["key": key, "reason": reason.rawValue, "catalog_version": String(catalogVersion)]
    }
}

public enum MediaResult: Sendable, Hashable {
    case file(URL)
    case fallback(MediaFailureReason)

    public var url: URL? {
        if case .file(let url) = self { return url }
        return nil
    }
}

public struct MediaContext: Sendable, Hashable {
    public var lang: String?
    public var platform: String
    public var segments: Set<String>
    public var appearance: MediaAppearance
    public var avif: Bool
    public var scale: Double

    public init(lang: String?, platform: String, segments: Set<String> = [], appearance: MediaAppearance = .light, avif: Bool = true, scale: Double = 2) {
        self.lang = lang
        self.platform = platform
        self.segments = segments
        self.appearance = appearance
        self.avif = avif
        self.scale = scale
    }
}
