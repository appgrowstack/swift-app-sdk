import Foundation

public struct ShortLink: Sendable, Hashable {
    public enum Kind: String, Sendable {
        case generated = "l"
        case named = "go"
    }

    public let domain: String
    public let code: String

    public var kind: Kind {
        Self.isGenerated(code) ? .generated : .named
    }

    public init?(domain: String, code: String) {
        guard Self.isGenerated(code) || Self.isNamed(code), !domain.isEmpty else { return nil }
        self.domain = domain.lowercased()
        self.code = code
    }

    public init?(url: URL) {
        guard url.scheme == "https", var host = url.host()?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let parts = url.path().split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2, let kind = Kind(rawValue: String(parts[0])) else { return nil }
        let code = String(parts[1])
        switch kind {
        case .generated: guard Self.isGenerated(code) else { return nil }
        case .named: guard Self.isNamed(code), !Self.isGenerated(code) else { return nil }
        }
        self.domain = host
        self.code = code
    }

    public var url: URL {
        URL(string: "https://\(domain)/\(kind.rawValue)/\(code)")!
    }

    static func isGenerated(_ code: String) -> Bool {
        code.utf8.count == 8
            && code.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
            && code.unicodeScalars.contains { ("A"..."Z").contains($0) }
    }

    static func isNamed(_ code: String) -> Bool {
        let scalars = Array(code.unicodeScalars)
        guard (2...40).contains(scalars.count), let first = scalars.first else { return false }
        func lowerOrDigit(_ s: Unicode.Scalar) -> Bool { ("a"..."z").contains(s) || ("0"..."9").contains(s) }
        return lowerOrDigit(first) && scalars.dropFirst().allSatisfy { lowerOrDigit($0) || $0 == "-" }
    }
}
