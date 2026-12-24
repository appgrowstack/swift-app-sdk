import Foundation
import RulesCore

public enum ConfigText {
    private static var lang: Regex<(Substring, Substring?)> { /[a-z]{2,3}(-[A-Za-z0-9]{2,8})*/ }

    public static func isText(_ value: JSONValue) -> Bool {
        guard let object = value.object, !object.isEmpty else { return false }
        return object.allSatisfy { tag, text in
            guard tag.wholeMatch(of: lang) != nil, let text = text.string else { return false }
            return (1...ConfigFlagType.stringMax).contains(text.utf16.count)
        }
    }

    public static func pick(_ value: JSONValue, lang: String?) -> String? {
        guard let object = value.object, let lang else { return nil }
        let parts = lang.split(separator: "-", omittingEmptySubsequences: false)
        for count in stride(from: parts.count, through: 1, by: -1) {
            if let text = object[parts.prefix(count).joined(separator: "-")]?.string { return text }
        }
        return nil
    }
}

public struct ConfigColor: Sendable, Hashable {
    public struct Components: Sendable, Hashable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        public init?(hex: String) {
            guard hex.wholeMatch(of: /#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?/) != nil,
                  let raw = UInt32(hex.dropFirst(), radix: 16) else { return nil }
            let rgba = hex.count == 7 ? raw << 8 | 0xFF : raw
            self.init(red: Double(rgba >> 24 & 0xFF) / 255, green: Double(rgba >> 16 & 0xFF) / 255,
                      blue: Double(rgba >> 8 & 0xFF) / 255, alpha: Double(rgba & 0xFF) / 255)
        }

        public var hex: String {
            let bytes = [red, green, blue, alpha].map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
            let text = bytes.map { String(format: "%02X", $0) }.joined()
            return "#" + (bytes[3] == 0xFF ? String(text.prefix(6)) : text)
        }
    }

    public let light: Components
    public let dark: Components

    public init(light: Components, dark: Components) {
        self.light = light
        self.dark = dark
    }

    public init(_ both: Components) {
        self.init(light: both, dark: both)
    }

    public init?(hex: String) {
        guard let both = Components(hex: hex) else { return nil }
        self.init(both)
    }

    public init?(light: String, dark: String) {
        guard let light = Components(hex: light), let dark = Components(hex: dark) else { return nil }
        self.init(light: light, dark: dark)
    }

    public init?(_ json: JSONValue) {
        switch json {
        case .string(let hex):
            self.init(hex: hex)
        case .object(let pair):
            guard pair.count == 2, let light = pair["light"]?.string, let dark = pair["dark"]?.string else { return nil }
            self.init(light: light, dark: dark)
        default:
            return nil
        }
    }

    public var json: JSONValue {
        light == dark ? .string(light.hex) : .object(["light": .string(light.hex), "dark": .string(dark.hex)])
    }
}
