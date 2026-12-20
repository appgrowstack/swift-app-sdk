import Foundation

public enum MediaSDK {
    public static let name = "swift-app-media"
    public static let version = "0.27.0"
}

public enum MediaKind: String, Sendable, Hashable, Codable {
    case image
    case lottie
    case video
    case audio
}

public enum MediaAccess: String, Sendable, Hashable, Codable {
    case `public`
    case premium
}

public enum MediaAppearance: String, Sendable, Hashable, Codable {
    case light
    case dark
}

public struct MediaFile: Sendable, Hashable, Codable {
    public let sha256: String
    public let type: String
    public let bytes: Int
    public let width: Int?
    public let height: Int?
    public let durationMs: Int?

    public init(sha256: String, type: String, bytes: Int, width: Int? = nil, height: Int? = nil, durationMs: Int? = nil) {
        self.sha256 = sha256
        self.type = type
        self.bytes = bytes
        self.width = width
        self.height = height
        self.durationMs = durationMs
    }

    enum CodingKeys: String, CodingKey {
        case sha256, type, bytes, width, height
        case durationMs = "duration_ms"
    }

    public static let extensions: [String: String] = [
        "image/avif": "avif",
        "image/webp": "webp",
        "application/json": "json",
        "video/mp4": "mp4",
        "audio/mp4": "m4a",
    ]

    public var fileExtension: String? { Self.extensions[type] }

    public var fileName: String? { fileExtension.map { "\(sha256).\($0)" } }
}

public struct MediaWhen: Sendable, Hashable, Codable {
    public let country: [String]?
    public let segment: [String]?
    public let platform: [String]?
    public let appearance: MediaAppearance?

    public init(country: [String]? = nil, segment: [String]? = nil, platform: [String]? = nil, appearance: MediaAppearance? = nil) {
        self.country = country
        self.segment = segment
        self.platform = platform
        self.appearance = appearance
    }
}

public struct MediaVariant: Sendable, Hashable, Codable {
    public let when: MediaWhen?
    public let langs: [String]?
    public let from: String?
    public let until: String?
    public let files: [MediaFile]

    public init(when: MediaWhen? = nil, langs: [String]? = nil, from: String? = nil, until: String? = nil, files: [MediaFile]) {
        self.when = when
        self.langs = langs
        self.from = from
        self.until = until
        self.files = files
    }
}

public struct MediaEntry: Sendable, Hashable, Codable {
    public let kind: MediaKind
    public let access: MediaAccess
    public let baseURL: URL?
    public let prefetch: Bool
    public let alt: [String: String]?
    public let poster: [MediaFile]?
    public let variants: [MediaVariant]

    public init(kind: MediaKind, access: MediaAccess, baseURL: URL? = nil, prefetch: Bool, alt: [String: String]? = nil,
                poster: [MediaFile]? = nil, variants: [MediaVariant]) {
        self.kind = kind
        self.access = access
        self.baseURL = baseURL
        self.prefetch = prefetch
        self.alt = alt
        self.poster = poster
        self.variants = variants
    }

    enum CodingKeys: String, CodingKey {
        case kind, access, prefetch, alt, poster, variants
        case baseURL = "base_url"
    }
}

public struct MediaCatalog: Sendable, Hashable {
    public let schemaVersion: Int
    public let project: String
    public let version: Int
    public let stage: String
    public let baseURL: URL
    public let media: [String: MediaEntry]

    public init(schemaVersion: Int = 1, project: String, version: Int, stage: String, baseURL: URL, media: [String: MediaEntry]) {
        self.schemaVersion = schemaVersion
        self.project = project
        self.version = version
        self.stage = stage
        self.baseURL = baseURL
        self.media = media
    }

    public static let supportedSchemaVersion = 1

    public static func decode(_ data: Data) -> MediaCatalog? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.schemaVersion == supportedSchemaVersion else { return nil }
        return MediaCatalog(schemaVersion: wire.schemaVersion, project: wire.project, version: wire.version, stage: wire.stage,
                            baseURL: wire.baseURL, media: wire.media.compactMapValues(\.entry))
    }

    public var fileNames: Set<String> {
        Set(media.values.flatMap { entry in (entry.variants.flatMap(\.files) + (entry.poster ?? [])).compactMap(\.fileName) })
    }

    public func url(of file: MediaFile, in entry: MediaEntry) -> URL? {
        guard entry.access == .public, let name = file.fileName else { return nil }
        return (entry.baseURL ?? baseURL).appending(path: name)
    }

    private struct Wire: Decodable {
        let schemaVersion: Int
        let project: String
        let version: Int
        let stage: String
        let baseURL: URL
        let media: [String: Lenient]

        enum CodingKeys: String, CodingKey {
            case project, version, stage, media
            case schemaVersion = "schema_version"
            case baseURL = "base_url"
        }
    }

    private struct Lenient: Decodable {
        let entry: MediaEntry?

        init(from decoder: any Decoder) throws {
            entry = try? MediaEntry(from: decoder)
        }
    }
}
