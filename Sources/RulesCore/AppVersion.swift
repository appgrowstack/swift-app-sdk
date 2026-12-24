public struct AppVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ text: String) {
        self.init(text, parts: 1...4)
    }

    public init?(appVersion text: String) {
        self.init(text, parts: 2...3)
    }

    private init?(_ text: String, parts allowed: ClosedRange<Int>) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard allowed.contains(parts.count), parts.allSatisfy(Self.isDigits) else { return nil }
        let numbers = parts.prefix(3).compactMap { Int($0) }
        guard numbers.count == min(parts.count, 3) else { return nil }
        self.init(major: numbers[0], minor: numbers.count > 1 ? numbers[1] : 0, patch: numbers.count > 2 ? numbers[2] : 0)
    }

    public static func normalized(_ raw: String?) -> String {
        let parts = (raw ?? "").split(separator: ".", omittingEmptySubsequences: false).prefix(3)
        guard parts.count >= 2, parts.allSatisfy(isDigits) else { return "0.0" }
        return parts.joined(separator: ".")
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    private static func isDigits(_ part: Substring) -> Bool {
        !part.isEmpty && part.allSatisfy { ("0"..."9").contains($0) }
    }
}

public struct AppVersionRange: Sendable, Equatable {
    public let min: AppVersion
    public let exclude: [AppVersion]

    public init(min: AppVersion, exclude: [AppVersion] = []) {
        self.min = min
        self.exclude = exclude
    }

    public init?(_ json: JSONValue) {
        guard let object = json.object,
              let min = object["min"]?.string.flatMap(AppVersion.init(appVersion:)),
              let items = object["exclude"]?.array else { return nil }
        let exclude = items.compactMap { $0.string.flatMap(AppVersion.init(appVersion:)) }
        guard exclude.count == items.count else { return nil }
        self.init(min: min, exclude: exclude)
    }

    public func contains(_ version: AppVersion) -> Bool {
        version >= min && !exclude.contains(version)
    }

    public static func platforms(_ json: JSONValue?) -> [String: AppVersionRange]? {
        guard let object = json?.object else { return nil }
        let ranges = object.compactMapValues(AppVersionRange.init)
        return ranges.count == object.count ? ranges : nil
    }
}
