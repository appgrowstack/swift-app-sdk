import AppEnvironment
import AppGrowStackCore
import Foundation
import NoticesAppGrowStack
import NoticesCore
import RulesCore
import Testing

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var answers: [String: (Int, String)] = [:]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path())"
        let answer = lock.withLock { () -> (Int, String)? in
            requests.append(request)
            return answers[key]
        }
        guard let (status, body) = answer else { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

func stack(_ http: FakeHTTP) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "A1B2C3D4-0000-4000-8000-000000000001", assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.4.0", build: "140", environment: AppEnvironment(reason: .appStore), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: http)
}

struct NoticesAppGrowStackTests {
    @Test func feedAsksWithTheDeviceValues() async throws {
        let http = FakeHTTP()
        http.answers["GET /v1/notices"] = (200, #"{"notices":[{"id":"a","kind":"feature","importance":"normal","title":"t","body":"b","image":null,"link":null,"published_at":1765000000000,"ends_at":1767600000000,"read":false}],"unread":1,"card":null}"#)
        let feed = try await stack(http).noticeSource().feed()
        #expect(feed.notices.map(\.id) == ["a"])
        let req = http.requests[0]
        let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(items == [URLQueryItem(name: "lang", value: "ja"), URLQueryItem(name: "platform", value: "ios"), URLQueryItem(name: "app_version", value: "3.4.0")])
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer pk_KUdMabcdefghijklmnopqrst")
        #expect(req.value(forHTTPHeaderField: "AppGrowStack-Install") == "a1b2c3d4-0000-4000-8000-000000000001")
        #expect(req.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.4.0/swift-app-notices/\(NoticesSDK.version)")
    }

    @Test func markReadSendsIdsInChunksOfFifty() async throws {
        let http = FakeHTTP()
        http.answers["POST /v1/notices/read"] = (200, #"{"unread":3}"#)
        let ids = (0 ..< 60).map { "n\($0)" }
        let unread = try await stack(http).noticeSource().markRead(ids)
        #expect(unread == 3)
        #expect(http.requests.count == 2)
        let body = try JSONSerialization.jsonObject(with: http.requests[1].httpBody!) as! [String: [String]]
        #expect(body["ids"]?.count == 10)
        #expect(http.requests[0].value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func errorsAreTyped() async {
        let http = FakeHTTP()
        http.answers["GET /v1/notices"] = (503, "{}")
        await #expect(throws: NoticesAppGrowStackError.rejected(status: 503)) { try await stack(http).noticeSource().feed() }
        await #expect(throws: NoticesAppGrowStackError.self) { try await stack(FakeHTTP()).noticeSource().markRead(["a"]) }
    }
}
