import Foundation

public struct DeviceAttributionResolver: AttributionResolving {
    public let domains: Set<String>
    private let appleAds: any AppleAdsAttributionLookup

    public init(domains: Set<String>, appleAds: any AppleAdsAttributionLookup = AppleAdsAttributionAPI()) {
        self.domains = Set(domains.map { $0.lowercased() })
        self.appleAds = appleAds
    }

    public func resolve(_ request: AttributionRequest) async -> AttributionResolution {
        if let raw = request.openedURL, let match = fromOpenedURL(raw) {
            return .decided(match)
        }
        if let token = request.appleAdsToken {
            switch await fromAppleAds(token) {
            case .some(.some(let match)): return .decided(match)
            case .some(.none): break
            case .none: return .retryLater
            }
        }
        return .decided(Attribution(matchedBy: .organic, source: "organic"))
    }

    private func fromOpenedURL(_ raw: String) -> Attribution? {
        guard let url = URL(string: raw), var host = url.host()?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard domains.contains(host) else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let source = Self.norm(value("utm_source"), max: 40, hyphen: false)
        let medium = Self.norm(value("utm_medium"), max: 40, hyphen: true)
        let campaign = Self.norm(value("utm_campaign"), max: 64, hyphen: true)
        let link = ShortLink(url: URL(string: "https://\(host)\(url.path())")!)
        if let link {
            return Attribution(matchedBy: .openedURL, source: source ?? "short_link", medium: medium, campaign: campaign, code: link.code)
        }
        guard let source, source != "not_set" else { return nil }
        return Attribution(matchedBy: .openedURL, source: source, medium: medium, campaign: campaign)
    }

    private func fromAppleAds(_ token: String) async -> Attribution?? {
        guard let (status, body) = try? await appleAds.lookup(token) else { return nil }
        if status == 400 { return .some(nil) }
        guard status == 200 else { return nil }
        struct Answer: Decodable {
            let attribution: Bool?
            let campaignId: Int?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: body), answer.attribution == true else { return .some(nil) }
        let campaign = answer.campaignId.flatMap { Self.norm(String($0), max: 64, hyphen: true) }
        return .some(Attribution(matchedBy: .appleAds, source: "apple_ads", medium: "search", campaign: campaign))
    }

    static func norm(_ value: String?, max: Int, hyphen: Bool) -> String? {
        guard let value, !value.isEmpty else { return nil }
        var out = ""
        var inRun = false
        for scalar in value.lowercased().unicodeScalars {
            let ok = ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "_" || (hyphen && scalar == "-")
            if ok {
                out.unicodeScalars.append(scalar)
                inRun = false
            } else if !inRun {
                out.append("_")
                inRun = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let cut = String(trimmed.prefix(max))
        return cut.isEmpty ? nil : cut
    }
}

public protocol AppleAdsAttributionLookup: Sendable {
    func lookup(_ token: String) async throws -> (status: Int, body: Data)
}

public struct AppleAdsAttributionAPI: AppleAdsAttributionLookup {
    public static let endpoint = URL(string: "https://api-adservices.apple.com/api/v1/")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func lookup(_ token: String) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(token.utf8)
        let (body, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
    }
}
