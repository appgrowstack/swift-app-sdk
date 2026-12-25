import AppGrowStackCore
import CampaignCore
import Foundation
import RulesCore

public struct AppGrowStackScreenSurfaceFetcher: ScreenSurfaceFetching {
    public static let userHeader = "AppGrowStack-User"

    let stack: AppGrowStack
    let token: @Sendable () async -> String?

    public init(stack: AppGrowStack, userToken: @escaping @Sendable () async -> String?) {
        self.stack = stack
        token = userToken
    }

    public func person() -> String? {
        stack.adoptedPerson
    }

    public func userToken() async -> String? {
        await token()
    }

    public func compose(_ ask: ScreenSurfaceAsk, userToken: String) async throws -> AsyncThrowingStream<Data, any Error> {
        var request = request("/v1/ai/surfaces", body: ask.body, userToken: userToken)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (chunks, response) = try await stack.stream(request)
        guard response.statusCode == 200 else { throw AppGrowStackScreenSurfaceFailure(status: response.statusCode) }
        return chunks
    }

    public func reportBad(call: String, userToken: String) async throws {
        let request = request("/v1/ai/calls/\(call)/feedback", body: .object(["rating": .string("bad")]), userToken: userToken)
        let (_, response) = try await stack.send(request)
        guard (200 ..< 300).contains(response.statusCode) else { throw AppGrowStackScreenSurfaceFailure(status: response.statusCode) }
    }

    private func request(_ path: String, body: JSONValue, userToken: String) -> URLRequest {
        var request = stack.request("POST", path, sdk: CampaignSDK.name, version: CampaignSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userToken, forHTTPHeaderField: Self.userHeader)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpBody = body.data()
        return request
    }
}

public struct AppGrowStackScreenSurfaceFailure: Error, Sendable, Hashable {
    public let status: Int
}

extension AppGrowStack {
    @MainActor
    public func screenSurfaces(userToken: @escaping @Sendable () async -> String?) -> ScreenSurfaces {
        ScreenSurfaces(fetcher: AppGrowStackScreenSurfaceFetcher(stack: self, userToken: userToken))
    }
}
