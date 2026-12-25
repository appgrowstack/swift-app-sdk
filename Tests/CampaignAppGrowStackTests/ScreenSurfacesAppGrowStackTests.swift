import AppEnvironment
import AppGrowStackCore
@testable import CampaignAppGrowStack
import CampaignCore
import Foundation
import RulesCore
import Testing

private let publicKey = "pk_KUdMabcdefghijklmnopqrst"
private let call = "aic_A1b2C3d4E5f6G7h8I9j0"
private let ask = ScreenSurfaceAsk(sha256: "a", task: "week_review", lang: "ja", facts: ["count": .int(5)], privateNames: ["name"])

private actor AnsweringHTTP: AppGrowStackHTTP {
    private(set) var requests: [URLRequest] = []
    private let status: Int
    private let body: String

    init(status: Int, body: String = "") {
        self.status = status
        self.body = body
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let url = try #require(request.url)
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}

private final class StreamingAnswer: URLProtocol {
    static let text = "data: {\"文字\":\"日本語\"}\r\n\r\ndata: end"

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = Array(Self.text.utf8)
        for start in stride(from: 0, to: bytes.count, by: 5) {
            client?.urlProtocol(self, didLoad: Data(bytes[start ..< min(start + 5, bytes.count)]))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct ScreenSurfacesAppGrowStackTests {
    private func fetcher(_ http: AnsweringHTTP) -> AppGrowStackScreenSurfaceFetcher {
        let stack = AppGrowStack(publicKey: publicKey, signingKeys: [], server: .staging, installID: "install",
                                 assignment: { nil }, storefront: { nil },
                                 app: AppGrowStackApp(version: "1.0.0", build: "1", environment: AppEnvironment(reason: .appStore), lang: "ja", region: "JP"),
                                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "device"),
                                 http: http, meStore: MemoryAppGrowStackMeStore())
        return AppGrowStackScreenSurfaceFetcher(stack: stack, userToken: { "user" })
    }

    @Test func theRequestCarriesTheAskAndTheUserToken() async throws {
        let http = AnsweringHTTP(status: 200, body: "data: 1\n\n")
        var text = ""
        for try await chunk in try await fetcher(http).compose(ask, userToken: "user") { text += String(decoding: chunk, as: UTF8.self) }
        #expect(text == "data: 1\n\n")
        let request = try #require(await http.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/v1/ai/surfaces")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(publicKey)")
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-User") == "user")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.httpBody.flatMap(JSONValue.parse(_:)) == ask.body)
    }

    @Test(arguments: [400, 401, 403, 404, 429, 503])
    func aRefusalIsAnError(_ status: Int) async {
        await #expect(throws: AppGrowStackScreenSurfaceFailure.self) {
            _ = try await fetcher(AnsweringHTTP(status: status)).compose(ask, userToken: "user")
        }
    }

    @Test func thePersonIsTheOneTheAppAdoptedAndNotTheInstall() {
        let fetcher = fetcher(AnsweringHTTP(status: 200))
        #expect(fetcher.person() == nil)
        fetcher.stack.adopt(AppGrowStackIdentity(personID: "uid:u1", merged: false))
        #expect(fetcher.person() == "uid:u1")
        fetcher.stack.forgetIdentity()
        #expect(fetcher.person() == nil)
    }

    @MainActor
    @Test(.timeLimit(.minutes(1))) func theHostIsToldWhenThePersonChanges() async {
        let stack = fetcher(AnsweringHTTP(status: 200)).stack
        let host = stack.remoteScreenHost(purchases: nil, userToken: { "user" }, record: { _ in })
        stack.adopt(AppGrowStackIdentity(personID: "uid:u1", merged: false))
        #expect(host.personTurn == 1)
        stack.adopt(AppGrowStackIdentity(personID: "uid:u1", merged: false))
        #expect(host.personTurn == 1)
        stack.forgetPerson()
        #expect(host.personTurn == 2)
        await Task.detached { stack.adopt(AppGrowStackIdentity(personID: "uid:u2", merged: false)) }.value
        while host.personTurn < 3, !Task.isCancelled { await Task.yield() }
        #expect(host.personTurn == 3)
    }

    @MainActor
    @Test func factsReadForThePersonBeforeAreNotSentWhenAdoptRanOffTheMainThread() async {
        let http = AnsweringHTTP(status: 200)
        let stack = fetcher(http).stack
        stack.adopt(AppGrowStackIdentity(personID: "uid:u1", merged: false))
        let host = stack.remoteScreenHost(purchases: nil, userToken: { "user" }, record: { _ in })
        var before = RemoteScreenRequest(screen: RemoteScreenSpec(id: "week", sha256: "a", kind: .sheet, minHost: ["ios": "0.1.0"], facts: ["count"],
                                                                  surface: ScreenSurfaceSpec(task: "week_review", send: ["count"])),
                                         placement: "week", facts: ["count": .int(5)])
        before.personTurn = host.personTurn
        let adopted = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            stack.adopt(AppGrowStackIdentity(personID: "uid:u2", merged: false))
            adopted.signal()
        }
        wait(for: adopted)
        #expect(host.personTurn == 0)
        #expect(await !host.prepareSurface(before))
        #expect(await http.requests.allSatisfy { $0.url?.path() != "/v1/ai/surfaces" })
    }

    private func wait(for semaphore: DispatchSemaphore) { semaphore.wait() }

    @Test func aReportIsSentForTheCall() async throws {
        let http = AnsweringHTTP(status: 204)
        try await fetcher(http).reportBad(call: call, userToken: "user")
        let request = try #require(await http.requests.first)
        #expect(request.url?.path() == "/v1/ai/calls/\(call)/feedback")
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-User") == "user")
        #expect(request.httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"rating":"bad"}"#)
    }

    @Test func theSessionStreamsEveryByteLineByLine() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StreamingAnswer.self]
        let http = URLSessionAppGrowStackHTTP(session: URLSession(configuration: configuration))
        let (chunks, response) = try await http.stream(URLRequest(url: try #require(URL(string: "https://surfaces.invalid/"))))
        var got: [String] = []
        for try await chunk in chunks { got.append(String(decoding: chunk, as: UTF8.self)) }
        #expect(response.statusCode == 200)
        #expect(got.joined() == StreamingAnswer.text)
        #expect(got.count == 3)
    }
}
