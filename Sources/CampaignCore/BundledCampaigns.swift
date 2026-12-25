import Foundation
import RulesCore

struct BundledCampaignsFile {
    let set: Data
    let bundles: [String: Data]

    init(_ data: Data, keys: [SigningKey]) throws(BundledCampaigns.Unusable) {
        guard let root = JSONValue.parse(data)?.object, let set = root["set"], set.object != nil else { throw .malformed }
        let setData = SetSignature.canonical(set)
        guard SetSignature.verify(setData, keys: keys) else { throw .badSignature }
        self.set = setData
        bundles = (root["bundles"]?.object ?? [:]).compactMapValues { $0.string.map { Data($0.utf8) } }
            .filter { RemoteScreenBundles.sha256($0.value) == $0.key }
    }
}

public struct BundledCampaigns: CampaignSetFetching {
    public enum Unusable: Error, Equatable {
        case missing
        case malformed
        case badSignature
    }

    public let signingKeys: [SigningKey]
    private let screens: RemoteScreenBundles
    private let read: @Sendable () -> Data?

    public init(signingKeys: [SigningKey], screens: RemoteScreenBundles, read: @escaping @Sendable () -> Data?) {
        self.signingKeys = signingKeys
        self.screens = screens
        self.read = read
    }

    @concurrent
    public func fetch(etag: String?) async throws -> CampaignFetchResult {
        guard let data = read() else { throw Unusable.missing }
        let file = try BundledCampaignsFile(data, keys: signingKeys)
        screens.seed(file.bundles)
        return try await BundledCampaignSetFetcher(data: file.set).fetch(etag: etag)
    }
}
