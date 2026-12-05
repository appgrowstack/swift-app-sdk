import Foundation

extension AppGrowStack {
    public static let ownerClaimPath = "/app/owner-claim/"

    public static func ownerClaimToken(in url: URL) -> String? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix(ownerClaimPath) else { return nil }
        let token = String(path.dropFirst(ownerClaimPath.count))
        return token.wholeMatch(of: /[A-Za-z0-9]{32}/) == nil ? nil : token
    }

    @discardableResult
    public func claimOwner(_ url: URL) async -> Bool {
        guard let token = Self.ownerClaimToken(in: url) else { return false }
        var request = request("GET", "/v1/people/me/segments", sdk: AppGrowStackSDK.name, version: AppGrowStackSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(token, forHTTPHeaderField: "AppGrowStack-Owner-Claim")
        guard let (_, response) = try? await send(request) else { return false }
        return AppGrowStackAnswer(status: response.statusCode) == .accepted
    }
}
