import AppGrowStackCore
import AppLinks
import Foundation

public struct AppGrowStackAttributionResolver: AttributionResolving {
    let stack: AppGrowStack

    public func resolve(_ request: AttributionRequest) async -> AttributionResolution {
        var http = stack.request("POST", "/v1/links/attributions", sdk: AppLinksSDK.name, version: AppLinksSDK.version)
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = request
        body.installID = stack.installID
        guard let encoded = try? JSONEncoder().encode(body) else { return .rejected }
        http.httpBody = encoded
        guard let (data, response) = try? await stack.send(http) else { return .retryLater }
        switch AppGrowStackAnswer(status: response.statusCode) {
        case .accepted:
            guard let answer = try? JSONDecoder().decode(Attribution.self, from: data) else { return .retryLater }
            return .decided(answer)
        case .rejected:
            return .rejected
        case .retryLater:
            return .retryLater
        }
    }
}

extension AppGrowStack {
    public func attributionResolver() -> AppGrowStackAttributionResolver {
        AppGrowStackAttributionResolver(stack: self)
    }

    @MainActor
    public func attributionReporter(storage: any AttributionStorage = UserDefaultsAttributionStorage(),
                                    appleAds: any AppleAdsTokenSource = AdServicesTokenSource()) -> AttributionReporter? {
        guard !app.environment.isSandbox else { return nil }
        return AttributionReporter(installID: installID, appVersion: app.version, resolver: attributionResolver(), storage: storage,
                                   appleAds: appleAds, firstOpenAt: firstSeenAt)
    }
}
