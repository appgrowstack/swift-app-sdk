import Foundation

struct ConfigVersion: Sendable, Hashable, Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts.prefix(3) {
            guard Self.isDigits(part), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        while numbers.count < 3 { numbers.append(0) }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
    }

    init?(appVersion text: String) {
        guard (2...3).contains(text.split(separator: ".", omittingEmptySubsequences: false).count) else { return nil }
        self.init(text)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    private static func isDigits(_ part: Substring) -> Bool {
        !part.isEmpty && part.allSatisfy { ("0"..."9").contains($0) }
    }
}

struct ConfigVersionRange: Sendable, Equatable {
    let min: ConfigVersion
    let exclude: [ConfigVersion]

    init?(_ json: ConfigJSON) {
        guard let object = json.object,
              let min = object["min"]?.string.flatMap(ConfigVersion.init(appVersion:)),
              let items = object["exclude"]?.array else { return nil }
        var exclude: [ConfigVersion] = []
        for item in items {
            guard let version = item.string.flatMap(ConfigVersion.init(appVersion:)) else { return nil }
            exclude.append(version)
        }
        self.min = min
        self.exclude = exclude
    }

    func contains(_ version: ConfigVersion) -> Bool {
        version >= min && !exclude.contains(version)
    }

    static func platforms(_ json: ConfigJSON) -> [String: ConfigVersionRange]? {
        guard let object = json.object else { return nil }
        var ranges: [String: ConfigVersionRange] = [:]
        for (platform, value) in object {
            guard let range = ConfigVersionRange(value) else { return nil }
            ranges[platform] = range
        }
        return ranges
    }

    static func fits(_ ranges: [String: ConfigVersionRange]?, facts: [String: ConfigJSON]) -> Bool {
        guard let ranges else { return true }
        guard let platform = facts["platform"]?.string, let text = facts["app_version"]?.string,
              let range = ranges[platform], let version = ConfigVersion(text) else { return false }
        return range.contains(version)
    }
}
