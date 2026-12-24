import AppGrowStackCore
import ConfigCore
import Foundation
import RulesCore

public struct AppGrowStackConfigSetSource: ConfigSetSource {
    let stack: AppGrowStack
    let fallback: (any ConfigSetSource)?

    public var signingKeys: [SigningKey] { stack.signingKeys }

    public func fetch(etag: String?) async throws -> ConfigFetchResult {
        do {
            return try await fromServer(etag: etag)
        } catch {
            guard etag == nil, let fallback else { throw error }
            return try await fallback.fetch(etag: nil)
        }
    }

    private func fromServer(etag: String?) async throws -> ConfigFetchResult {
        var request = stack.request("GET", "/v1/config/sets/\(stack.publicKey)", sdk: ConfigSDK.name, version: ConfigSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await stack.send(request)
        switch response.statusCode {
        case 200: return .fetched(data, etag: response.value(forHTTPHeaderField: "ETag"))
        case 304: return .notModified
        default: throw ConfigSetFetchFailure(status: response.statusCode)
        }
    }
}

extension AppGrowStack {
    public func configSource(fallback: (any ConfigSetSource)? = nil) -> AppGrowStackConfigSetSource {
        AppGrowStackConfigSetSource(stack: self, fallback: fallback)
    }

    public func configAssignment(timeout: Duration = .seconds(2)) async -> ConfigAssignment {
        await ConfigAssignment.resolve(installID: installID, timeout: timeout)
    }
}

extension AppGrowStack {
    public func usePreview(_ config: RemoteConfigValues) {
        onPreview { [weak config] link in config?.preview = ConfigPreview(link.variants) }
    }
}

extension AppGrowStackAssignment {
    public init(_ assignment: ConfigAssignment) {
        self.init(source: assignment.source.rawValue, id: assignment.id)
    }

    public static func resolve(installID: String, timeout: Duration = .seconds(2)) async -> AppGrowStackAssignment {
        AppGrowStackAssignment(await ConfigAssignment.resolve(installID: installID, timeout: timeout))
    }
}
