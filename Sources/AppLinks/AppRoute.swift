import Foundation

public enum AppRouteNeed: String, Codable, Sendable, Hashable, CaseIterable {
    case onboarded
    case signedIn = "signed_in"
    case premium
}

public struct AppRouteParam: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case `enum`
        case int
        case id
    }

    public var type: Kind
    public var values: [String]?

    public init(type: Kind, values: [String]? = nil) {
        self.type = type
        self.values = values
    }

    func accepts(_ value: String) -> Bool {
        switch type {
        case .enum: return values?.contains(value) ?? false
        case .int: return LinkText.isInt(value)
        case .id: return LinkText.isID(value)
        }
    }
}

public struct LinkPreview: Codable, Sendable, Hashable {
    public var title: String?
    public var description: String?
    public var image: String?

    public init(title: String? = nil, description: String? = nil, image: String? = nil) {
        self.title = title
        self.description = description
        self.image = image
    }
}

public struct AppRoute: Codable, Sendable, Hashable {
    public var id: String
    public var path: String
    public var title: String
    public var params: [String: AppRouteParam]
    public var needs: Set<AppRouteNeed>
    public var og: LinkPreview?
    public var webFallback: String?

    public init(id: String, path: String, title: String = "", params: [String: AppRouteParam] = [:], needs: Set<AppRouteNeed> = [],
                og: LinkPreview? = nil, webFallback: String? = nil) {
        self.id = id
        self.path = path
        self.title = title
        self.params = params
        self.needs = needs
        self.og = og
        self.webFallback = webFallback
    }

    enum CodingKeys: String, CodingKey {
        case id, path, title, params, needs, og
        case webFallback = "web_fallback"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        path = try container.decode(String.self, forKey: .path)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        params = try container.decodeIfPresent([String: AppRouteParam].self, forKey: .params) ?? [:]
        needs = Set(try container.decodeIfPresent([String].self, forKey: .needs)?.compactMap(AppRouteNeed.init(rawValue:)) ?? [])
        og = try container.decodeIfPresent(LinkPreview.self, forKey: .og)
        webFallback = try container.decodeIfPresent(String.self, forKey: .webFallback)
    }

    enum Segment: Equatable {
        case literal(String)
        case param(String)
    }

    var segments: [Segment] {
        path.split(separator: "/", omittingEmptySubsequences: false).map { part in
            let text = String(part)
            if text.hasPrefix("{"), text.hasSuffix("}"), text.count > 2 { return .param(String(text.dropFirst().dropLast())) }
            return .literal(text)
        }
    }

    var paramNames: [String] {
        segments.compactMap { if case .param(let name) = $0 { name } else { nil } }
    }

    var literalCount: Int {
        segments.filter { if case .literal = $0 { true } else { false } }.count
    }
}

public struct AppRouteDestination: Codable, Sendable, Hashable {
    public var route: String
    public var params: [String: String]

    public init(route: String, params: [String: String] = [:]) {
        self.route = route
        self.params = params
    }
}

public struct AppRoutesFile: Codable, Sendable, Hashable {
    public var scheme: String?
    public var routes: [AppRoute]

    public init(scheme: String? = nil, routes: [AppRoute]) {
        self.scheme = scheme
        self.routes = routes
    }

    public init(data: Data) throws {
        self = try JSONDecoder().decode(AppRoutesFile.self, from: data)
    }

    public init(bundle: Bundle = .main, resource: String = "routes") throws {
        guard let url = bundle.url(forResource: resource, withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        try self.init(data: Data(contentsOf: url))
    }
}

enum LinkText {
    static func isInt(_ value: String) -> Bool {
        let digits = Array(value.unicodeScalars)
        guard (1...16).contains(digits.count), digits.allSatisfy(isDigit) else { return false }
        return digits.count == 1 || digits[0] != "0"
    }

    static func isID(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        return (1...64).contains(scalars.count) && scalars.allSatisfy { isAlnum($0) || $0 == "-" }
    }

    static func isLinkCode(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        if (scalars.count == 8 || scalars.count == 16), scalars.allSatisfy(isAlnum) { return true }
        guard (2...40).contains(scalars.count), let first = scalars.first, isLowerOrDigit(first) else { return false }
        return scalars.dropFirst().allSatisfy { isLowerOrDigit($0) || $0 == "-" }
    }

    static func isDigit(_ s: Unicode.Scalar) -> Bool { ("0"..."9").contains(s) }
    static func isLowerOrDigit(_ s: Unicode.Scalar) -> Bool { ("a"..."z").contains(s) || isDigit(s) }
    static func isAlnum(_ s: Unicode.Scalar) -> Bool { isLowerOrDigit(s) || ("A"..."Z").contains(s) }

    static let componentAllowed: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return set
    }()

    static func encodeComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: componentAllowed) ?? value
    }
}
