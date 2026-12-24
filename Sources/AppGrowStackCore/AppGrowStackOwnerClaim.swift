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
        return await me.claimOwner(token: token)
    }
}
