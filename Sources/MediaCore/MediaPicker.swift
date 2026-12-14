import Foundation

public struct MediaDevice: Sendable, Hashable {
    public var today: String
    public var lang: String?
    public var country: String?
    public var segments: Set<String>
    public var platform: String
    public var appearance: MediaAppearance
    public var avif: Bool
    public var scale: Double
    public var displayWidth: Double?

    public init(today: String, lang: String?, country: String?, segments: Set<String>, platform: String,
                appearance: MediaAppearance, avif: Bool, scale: Double, displayWidth: Double?) {
        self.today = today
        self.lang = lang
        self.country = country
        self.segments = segments
        self.platform = platform
        self.appearance = appearance
        self.avif = avif
        self.scale = scale
        self.displayWidth = displayWidth
    }
}

public struct MediaPick: Sendable, Hashable {
    public let variant: Int
    public let file: MediaFile

    public init(variant: Int, file: MediaFile) {
        self.variant = variant
        self.file = file
    }
}

public enum MediaPicker {
    public static let appearanceWeight = 8
    public static let segmentWeight = 4
    public static let countryWeight = 2
    public static let langWeight = 1

    public static func pick(_ entry: MediaEntry, device: MediaDevice) -> MediaPick? {
        guard let index = variant(entry.variants, device: device), let file = file(entry.variants[index].files, device: device) else { return nil }
        return MediaPick(variant: index, file: file)
    }

    public static func variant(_ variants: [MediaVariant], device: MediaDevice) -> Int? {
        var best: (index: Int, weight: Int)?
        for (index, variant) in variants.enumerated() where inPeriod(variant, today: device.today) {
            guard let weight = weight(variant, device: device) else { continue }
            if best == nil || weight > best!.weight { best = (index, weight) }
        }
        return best?.index
    }

    public static func file(_ files: [MediaFile], device: MediaDevice) -> MediaFile? {
        let candidates = preferredFormat(files.filter { $0.fileExtension != nil }, avif: device.avif)
        let sized = candidates.filter { $0.width != nil }.sorted { $0.width! < $1.width! }
        guard let largest = sized.last else { return candidates.first }
        guard let width = device.displayWidth else { return largest }
        let target = width * device.scale
        return sized.first { Double($0.width!) >= target } ?? largest
    }

    static func inPeriod(_ variant: MediaVariant, today: String) -> Bool {
        (variant.from.map { $0 <= today } ?? true) && (variant.until.map { today <= $0 } ?? true)
    }

    static func weight(_ variant: MediaVariant, device: MediaDevice) -> Int? {
        var weight = 0
        if let when = variant.when {
            if let countries = when.country {
                guard let country = device.country, countries.contains(country) else { return nil }
                weight += countryWeight
            }
            if let segments = when.segment {
                guard segments.contains(where: device.segments.contains) else { return nil }
                weight += segmentWeight
            }
            if let platforms = when.platform, !platforms.contains(device.platform) { return nil }
            if let appearance = when.appearance {
                guard appearance == device.appearance else { return nil }
                weight += appearanceWeight
            }
        }
        if let langs = variant.langs {
            guard MediaLang.matches(langs, device.lang) else { return nil }
            weight += langWeight
        }
        return weight
    }

    static func preferredFormat(_ files: [MediaFile], avif: Bool) -> [MediaFile] {
        let avifFiles = files.filter { $0.type == "image/avif" }
        let webpFiles = files.filter { $0.type == "image/webp" }
        if avif, !avifFiles.isEmpty { return avifFiles }
        if !webpFiles.isEmpty { return webpFiles }
        return files
    }
}

public enum MediaLang {
    struct Tag: Equatable {
        let language: String
        let script: String?
        let region: String?
    }

    static let legacy = ["in": "id", "iw": "he", "ji": "yi", "jw": "jv", "tl": "fil", "mo": "ro", "no": "nb"]
    static let traditionalChineseRegions: Set<String> = ["TW", "HK", "MO"]

    public static func matches(_ available: [String], _ tag: String?) -> Bool {
        guard let tag, let want = parse(tag, guessScript: true) else { return false }
        return available.contains { key in
            guard let offered = parse(key, guessScript: false), offered.language == want.language else { return false }
            return offered.script == nil || want.script == nil || offered.script == want.script
        }
    }

    static func parse(_ tag: String, guessScript: Bool) -> Tag? {
        let parts = tag.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let head = parts.first?.lowercased(), head.wholeMatch(of: /[a-z]{2,3}/) != nil else { return nil }
        let language = legacy[head] ?? head
        var script: String?
        var region: String?
        for part in parts.dropFirst() {
            if script == nil, region == nil, part.wholeMatch(of: /[A-Za-z]{4}/) != nil {
                script = part.prefix(1).uppercased() + part.dropFirst().lowercased()
            } else if region == nil, part.wholeMatch(of: /[A-Za-z]{2}|[0-9]{3}/) != nil {
                region = part.uppercased()
            }
        }
        if language == "zh", script == nil, guessScript || region != nil {
            script = region.map(traditionalChineseRegions.contains) == true ? "Hant" : "Hans"
        }
        return Tag(language: language, script: script, region: region)
    }
}
