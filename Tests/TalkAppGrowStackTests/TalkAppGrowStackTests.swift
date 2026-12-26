import AppEnvironment
import AppGrowStackCore
import Foundation
import RulesCore
import TalkAppGrowStack
import TalkCore
import Testing

private actor AnsweringHTTP: AppGrowStackHTTP {
    private(set) var requests: [URLRequest] = []
    private let status: Int

    init(_ status: Int) { self.status = status }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return (Data("data: 1\n\n".utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private let ask = TalkAsk(task: "consult", text: "不安", lang: "ja", now: Date(timeIntervalSince1970: 0))

struct TalkAppGrowStackTests {
    private func stack(_ http: AnsweringHTTP) -> AppGrowStack {
        AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [], server: .staging, installID: "install", assignment: { nil }, storefront: { nil },
                                 app: AppGrowStackApp(version: "1.0.0", build: "1", environment: AppEnvironment(reason: .appStore), lang: "ja", region: "JP"),
                                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "device"), http: http, meStore: MemoryAppGrowStackMeStore())
    }

    private func transport(_ http: AnsweringHTTP, token: String? = "user") -> AppGrowStackTalkTransport {
        AppGrowStackTalkTransport(stack: stack(http), userToken: { token })
    }

    @Test func theAskGoesWithTheUserToken() async throws {
        let http = AnsweringHTTP(200)
        for try await _ in try await transport(http).answer(ask) {}
        let request = try #require(await http.requests.first)
        #expect(request.url?.path() == "/v1/ai/surfaces")
        #expect(request.value(forHTTPHeaderField: "AppGrowStack-User") == "user")
        #expect(request.httpBody.flatMap(JSONValue.parse(_:)) == ask.body)
    }

    @Test func aTokenThatCannotBeRenewedOfflineIsOffline() async {
        let transport = AppGrowStackTalkTransport(stack: stack(AnsweringHTTP(200)), userToken: { throw URLError(.notConnectedToInternet) })
        var last: TalkAnswer?
        for await answer in TalkClient(transport: transport).answers(to: ask) { last = answer }
        #expect(last?.state == .failed(.offline))
    }

    @Test(arguments: [(401, TalkFailure.signedOut), (429, .limited), (502, .unavailable)])
    func theStatusBecomesAReason(_ status: Int, _ failure: TalkFailure) async {
        await #expect(throws: failure) { _ = try await transport(AnsweringHTTP(status)).answer(ask) }
    }

    @Test func withoutATokenNothingIsSent() async {
        let http = AnsweringHTTP(200)
        await #expect(throws: TalkFailure.signedOut) { _ = try await transport(http, token: nil).answer(ask) }
        #expect(await http.requests.isEmpty)
    }

    @Test func aBadAnswerIsReported() async throws {
        let http = AnsweringHTTP(202)
        try await transport(http).reportBad(call: "aic_A1b2C3d4E5f6G7h8I9j0")
        #expect(await http.requests.first?.url?.path() == "/v1/ai/calls/aic_A1b2C3d4E5f6G7h8I9j0/feedback")
    }
}
