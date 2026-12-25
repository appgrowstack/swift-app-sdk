import AppGrowStackCore
import CampaignCore
import ConfigCore
import Foundation
import RulesCore

public struct AppGrowStackCampaignSetFetcher: CampaignSetFetching {
    let stack: AppGrowStack
    let fallback: (any CampaignSetFetching)?

    public var signingKeys: [SigningKey] { stack.signingKeys }

    public func fetch(etag: String?) async throws -> CampaignFetchResult {
        do {
            return try await fromServer(etag: etag)
        } catch {
            guard etag == nil, let fallback else { throw error }
            return try await fallback.fetch(etag: nil)
        }
    }

    private func fromServer(etag: String?) async throws -> CampaignFetchResult {
        var request = stack.request("GET", "/v1/campaigns/sets/\(stack.publicKey)", sdk: CampaignSDK.name, version: CampaignSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await stack.send(request)
        switch response.statusCode {
        case 200: return .fetched(data, etag: response.value(forHTTPHeaderField: "ETag"))
        case 304: return .notModified
        default: throw CampaignSetFetchFailure(status: response.statusCode)
        }
    }
}

extension AppGrowStack {
    public var campaignContext: CampaignContext {
        CampaignContext(
            platform: app.platform, appVersion: app.version, build: app.build, channel: app.channel,
            lang: app.lang, region: app.region ?? "", firstSeenAt: firstSeenAt
        )
    }

    public func campaignSource(fallback: (any CampaignSetFetching)? = nil) -> AppGrowStackCampaignSetFetcher {
        AppGrowStackCampaignSetFetcher(stack: self, fallback: fallback)
    }

    public func bundledCampaignSource(_ read: @escaping @Sendable () -> Data? = AppGrowStack.bundledCampaigns(),
                                      store: any RemoteScreenBundleStore = FileRemoteScreenBundleStore()) -> BundledCampaigns {
        BundledCampaigns(signingKeys: signingKeys, screens: screenBundles(store: store), read: read)
    }
}

extension CampaignParams {
    public static func config(_ config: @escaping @Sendable () -> RemoteConfigValues? = { RemoteConfigValues.current }) -> CampaignParams {
        CampaignParams(
            read: { key, kind in
                guard let config = config() else { return nil }
                let read = config.read(key, as: kind == .text ? .text : .string, default: .null)
                return read.value.string
            },
            expose: { key in config()?.expose(key, surface: .screen) }
        )
    }
}

public struct AppGrowStackCampaignClock: CampaignClock {
    let clock: AppGrowStackClock

    public init(_ clock: AppGrowStackClock) {
        self.clock = clock
    }

    public var now: Date { clock.now() }

    public func sleep(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

extension AppGrowStack {
    public var campaignClock: AppGrowStackCampaignClock { AppGrowStackCampaignClock(clock) }
}
