import AppGrowStackCore
import Foundation
import NoticesCore

public enum NoticesAppGrowStackError: Error, Sendable, Equatable {
    case transport(String)
    case rejected(status: Int)
    case unreadable
}

public struct AppGrowStackNoticeSource: NoticeSource {
    let stack: AppGrowStack

    public init(stack: AppGrowStack) { self.stack = stack }

    public func feed() async throws -> NoticeFeed {
        var request = stack.request("GET", "/v1/notices", query: [
            URLQueryItem(name: "lang", value: stack.app.lang),
            URLQueryItem(name: "platform", value: stack.app.platform),
            URLQueryItem(name: "app_version", value: stack.app.version),
        ], sdk: NoticesSDK.name, version: NoticesSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        let data = try await send(request)
        do { return try NoticeFeed.decode(data) } catch { throw NoticesAppGrowStackError.unreadable }
    }

    public func markRead(_ ids: [String]) async throws -> Int {
        struct Body: Encodable { let ids: [String] }
        struct Answer: Decodable { let unread: Int }
        var unread = 0
        for chunk in stride(from: 0, to: ids.count, by: 50).map({ Array(ids[$0 ..< min($0 + 50, ids.count)]) }) {
            var request = stack.request("POST", "/v1/notices/read", sdk: NoticesSDK.name, version: NoticesSDK.version)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(Body(ids: chunk))
            let data = try await send(request)
            guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw NoticesAppGrowStackError.unreadable }
            unread = answer.unread
        }
        return unread
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await stack.send(request)
        } catch {
            throw NoticesAppGrowStackError.transport(error.localizedDescription)
        }
        guard (200 ..< 300).contains(response.statusCode) else { throw NoticesAppGrowStackError.rejected(status: response.statusCode) }
        return data
    }
}

extension AppGrowStack {
    public func noticeSource() -> AppGrowStackNoticeSource {
        AppGrowStackNoticeSource(stack: self)
    }
}
