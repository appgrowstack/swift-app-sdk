import AppGrowStackCore
import Foundation
import RulesCore
import TalkCore

public struct AppGrowStackTalkTransport: TalkTransport {
    public static let userHeader = "AppGrowStack-User"

    private let stack: AppGrowStack
    private let userToken: @Sendable () async throws -> String?

    public init(stack: AppGrowStack, userToken: @escaping @Sendable () async throws -> String?) {
        self.stack = stack
        self.userToken = userToken
    }

    public func answer(_ ask: TalkAsk) async throws -> AsyncThrowingStream<Data, any Error> {
        var request = try await request("/v1/ai/surfaces", body: ask.body)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (chunks, response) = try await stack.stream(request)
        if let failure = Self.failure(response.statusCode) { throw failure }
        return chunks
    }

    public func reportBad(call: String) async throws {
        let request = try await request("/v1/ai/calls/\(call)/feedback", body: .object(["rating": .string("bad")]))
        let (_, response) = try await stack.send(request)
        if let failure = Self.failure(response.statusCode) { throw failure }
    }

    private func request(_ path: String, body: JSONValue) async throws -> URLRequest {
        guard let token = try await userToken(), !token.isEmpty else { throw TalkFailure.signedOut }
        var request = stack.request("POST", path, sdk: TalkSDK.name, version: TalkSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: Self.userHeader)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpBody = body.data()
        return request
    }

    private static func failure(_ status: Int) -> TalkFailure? {
        switch status {
        case 200 ..< 300: nil
        case 401: .signedOut
        case 429: .limited
        default: .unavailable
        }
    }
}

extension AppGrowStack {
    public func talk(userToken: @escaping @Sendable () async throws -> String?) -> TalkClient {
        TalkClient(transport: AppGrowStackTalkTransport(stack: self, userToken: userToken))
    }
}
