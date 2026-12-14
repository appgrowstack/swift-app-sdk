import Foundation

public struct AttributionRequest: Codable, Sendable, Equatable {
    public var installID: String
    public var platform: String
    public var appVersion: String
    public var firstOpenAt: Int64
    public var playInstallReferrer: String?
    public var openedURL: String?
    public var pastedURL: String?
    public var appleAdsToken: String?

    public init(installID: String, platform: String = "ios", appVersion: String, firstOpenAt: Int64,
                playInstallReferrer: String? = nil, openedURL: String? = nil, pastedURL: String? = nil, appleAdsToken: String? = nil) {
        self.installID = installID
        self.platform = platform
        self.appVersion = appVersion
        self.firstOpenAt = firstOpenAt
        self.playInstallReferrer = playInstallReferrer
        self.openedURL = openedURL
        self.pastedURL = pastedURL
        self.appleAdsToken = appleAdsToken
    }

    enum CodingKeys: String, CodingKey {
        case installID = "install_id"
        case platform
        case appVersion = "app_version"
        case firstOpenAt = "first_open_at"
        case playInstallReferrer = "play_install_referrer"
        case openedURL = "opened_url"
        case pastedURL = "pasted_url"
        case appleAdsToken = "apple_ads_token"
    }
}

public struct Attribution: Codable, Sendable, Equatable {
    public enum MatchedBy: String, Codable, Sendable {
        case playInstallReferrer = "play_install_referrer"
        case openedURL = "opened_url"
        case pastedURL = "pasted_url"
        case appleAds = "apple_ads"
        case organic
    }

    public var matchedBy: MatchedBy
    public var source: String
    public var medium: String?
    public var campaign: String?
    public var code: String?
    public var destination: AppRouteDestination?

    public init(matchedBy: MatchedBy, source: String, medium: String? = nil, campaign: String? = nil, code: String? = nil,
                destination: AppRouteDestination? = nil) {
        self.matchedBy = matchedBy
        self.source = source
        self.medium = medium
        self.campaign = campaign
        self.code = code
        self.destination = destination
    }

    enum CodingKeys: String, CodingKey {
        case matchedBy = "matched_by"
        case source, medium, campaign, code, destination
    }
}
