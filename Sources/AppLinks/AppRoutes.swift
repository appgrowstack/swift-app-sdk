import Foundation

public struct AppURLMatch: Sendable, Hashable {
    public var path: String
    public var code: String?
    public var destination: AppRouteDestination?
}

public struct FilledLinkPreview: Sendable, Hashable {
    public var title: String?
    public var description: String?
    public var image: String?
}

public struct AppRoutes: Sendable, Hashable {
    public static let pathPrefix = "/app/"

    public let webDomain: String
    public let scheme: String?
    public let routes: [AppRoute]

    public init(webDomain: String, scheme: String? = nil, routes: [AppRoute]) {
        self.webDomain = webDomain
        self.scheme = scheme
        self.routes = routes
    }

    public init(webDomain: String, file: AppRoutesFile) {
        self.init(webDomain: webDomain, scheme: file.scheme, routes: file.routes)
    }

    public func route(_ id: String) -> AppRoute? {
        routes.first { $0.id == id }
    }

    public func match(_ url: URL) -> AppURLMatch? {
        guard let components = URLComponents(url: httpsForm(of: url), resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, Self.bareHost(host) == Self.bareHost(webDomain)
        else { return nil }
        let rawPath = components.percentEncodedPath
        guard rawPath == "/app" || rawPath.hasPrefix(Self.pathPrefix) else { return nil }
        var path = String(rawPath.dropFirst(Self.pathPrefix.count))
        while path.hasSuffix("/") { path.removeLast() }
        let c = components.queryItems?.first { $0.name == "c" }?.value
        let code = c.flatMap { LinkText.isLinkCode($0) ? $0 : nil }
        let decoded = path.isEmpty ? [] : path.split(separator: "/", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding }
        guard decoded.allSatisfy({ $0 != nil }) else { return AppURLMatch(path: path, code: code, destination: nil) }
        let parts = decoded.compactMap { $0 }
        var best: (route: AppRoute, params: [String: String])?
        for route in routes {
            guard let params = Self.params(of: route, in: parts) else { continue }
            if best == nil || route.literalCount > best!.route.literalCount { best = (route, params) }
        }
        return AppURLMatch(path: path, code: code, destination: best.map { AppRouteDestination(route: $0.route.id, params: $0.params) })
    }

    public func problems(for destination: AppRouteDestination) -> [String] {
        guard let route = route(destination.route) else { return ["unknown route \(destination.route)"] }
        var out: [String] = []
        for name in route.paramNames {
            guard let value = destination.params[name] else {
                out.append("missing \(name)")
                continue
            }
            if route.params[name]?.accepts(value) != true { out.append("\(name) does not accept \(value)") }
        }
        for name in destination.params.keys.sorted() where route.params[name] == nil {
            out.append("\(name) is not a parameter of \(route.id)")
        }
        return out
    }

    public func url(for destination: AppRouteDestination, code: String? = nil) -> URL? {
        guard problems(for: destination).isEmpty, let route = route(destination.route) else { return nil }
        var text = "https://\(webDomain)\(Self.pathPrefix)\(Self.appPath(route, destination.params))"
        if let code { text += "?c=\(LinkText.encodeComponent(code))" }
        return URL(string: text)
    }

    public func preview(for destination: AppRouteDestination, override: LinkPreview? = nil) -> FilledLinkPreview {
        let fallback = route(destination.route)?.og
        func pick(_ key: KeyPath<LinkPreview, String?>) -> String? {
            Self.fill(override?[keyPath: key], destination.params) ?? Self.fill(fallback?[keyPath: key], destination.params)
        }
        let image = pick(\.image).map { $0.hasPrefix("https://") ? $0 : "https://\(webDomain)/\($0)" }
        return FilledLinkPreview(title: pick(\.title), description: pick(\.description), image: image)
    }

    func httpsForm(of url: URL) -> URL {
        guard let scheme, url.scheme?.lowercased() == scheme, url.host()?.lowercased() == "app",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        components.scheme = "https"
        components.host = webDomain
        components.percentEncodedPath = "/app" + components.percentEncodedPath
        return components.url ?? url
    }

    static func bareHost(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    static func params(of route: AppRoute, in parts: [String]) -> [String: String]? {
        let segments = route.segments
        guard segments.count == parts.count else { return nil }
        var params: [String: String] = [:]
        for (segment, part) in zip(segments, parts) {
            switch segment {
            case .literal(let literal):
                guard literal == part else { return nil }
            case .param(let name):
                guard let spec = route.params[name], spec.accepts(part) else { return nil }
                params[name] = part
            }
        }
        return params
    }

    static func appPath(_ route: AppRoute, _ params: [String: String]) -> String {
        route.segments.map { segment in
            switch segment {
            case .literal(let literal): literal
            case .param(let name): LinkText.encodeComponent(params[name] ?? "")
            }
        }.joined(separator: "/")
    }

    static func fill(_ text: String?, _ params: [String: String]) -> String? {
        guard let text else { return nil }
        var missing = false
        let out = text.replacing(/\{([a-z][a-z0-9_]{0,31})\}/) { match in
            guard let value = params[String(match.output.1)] else {
                missing = true
                return ""
            }
            return value
        }
        return missing ? nil : out
    }
}
