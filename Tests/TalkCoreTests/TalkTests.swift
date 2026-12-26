import Foundation
import RulesCore
@testable import TalkCore
import Testing

private let call = "aic_A1b2C3d4E5f6G7h8I9j0"
private let ask = TalkAsk(task: "consult", text: "席で何も話せない", lang: "ja", now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: 9 * 3600)!)

private struct ScriptedTransport: TalkTransport {
    var chunks: [String] = []
    var failure: (any Error)?
    var hangs = false

    func answer(_ ask: TalkAsk) async throws -> AsyncThrowingStream<Data, any Error> {
        if let failure, chunks.isEmpty { throw failure }
        return AsyncThrowingStream { continuation in
            chunks.forEach { continuation.yield(Data($0.utf8)) }
            if !hangs { continuation.finish(throwing: failure) }
        }
    }

    func reportBad(call: String) async throws {}
}

private func event(_ json: String) -> String { "data: \(json)\n\n" }
private let started = event(#"{"type":"RUN_STARTED","runId":"\#(call)","threadId":"\#(call)","protocolVersion":"1.0"}"#)
private let finished = event(#"{"type":"RUN_FINISHED"}"#)

private func snapshot(_ component: String) -> String {
    event(#"{"type":"ACTIVITY_SNAPSHOT","activityType":"a2ui-surface","content":{"a2ui_operations":[{"version":"1.0","createSurface":{"components":[{"id":"root","component":"Stack","children":["s0"]},\#(component)]}}]}}"#)
}

private let tip = snapshot(#"{"id":"s0","component":"Tip","text":"聞く方が楽です"}"#)
private let help = snapshot(#"{"id":"s0","component":"Help","title":"話せる所","text":"話してよい","links":[{"label":"見る","url":"https://example.com/"}]}"#)

private func last(_ transport: ScriptedTransport, sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .seconds(3600)) }) async -> TalkAnswer? {
    var latest: TalkAnswer?
    for await answer in TalkClient(transport: transport, sleep: sleep).answers(to: ask) { latest = answer }
    return latest
}

struct TalkCardTests {
    @Test(arguments: TalkCases.names("surfaces/talk"))
    func everyCardOfTheTableIsRead(_ name: String) throws {
        let components = try #require(TalkCases.load("surfaces/talk", name)["expect"]?.object?["components"]?.array)
        for component in components {
            let shown = try #require(component.object)
            let card = try #require(TalkCard(component: shown), "\(shown)")
            #expect(!card.plainText.isEmpty)
            #expect(try JSONDecoder().decode(TalkCard.self, from: JSONEncoder().encode(card)) == card)
        }
    }

    @Test func aCardThisVersionDoesNotKnowIsSkipped() {
        #expect(TalkCard(component: ["component": .string("Later"), "text": .string("x")]) == nil)
        #expect(TalkCard(component: ["component": .string("Ask"), "prompt": .string("x"), "answers": .array([.int(1)])]) == nil)
    }
}

struct TalkAskTests {
    @Test func theBodyHasTheLocalTimeAndStaysInTheLimits() throws {
        let long = TalkAsk(task: "consult", text: String(repeating: "あ", count: 1200), lang: "ja", now: ask.now, timeZone: ask.timeZone, notes: ["worry": "飲み会", "none": ""],
                           past: (0 ..< 14).map { .init(text: "\($0)", cards: [.tip(String(repeating: "い", count: 2000))]) }, turn: .init(thread: call, after: call))
        let input = try #require(long.body.object?["input"]?.object)
        #expect(input["now"]?.string == "1970-01-01T09:00")
        #expect(input["text"]?.string?.count == 1000)
        #expect(input["notes"] == .object(["worry": .string("飲み会")]))
        let past = try #require(input["past"]?.array)
        #expect(past.count == 12)
        #expect(past.first?.object?["text"]?.string == "2")
        #expect(past.first?.object?["shown"]?.string?.count == 1500)
        #expect(input["turn"]?.object?["after"]?.string == call)
    }
}

struct TalkClientTests {
    @Test func theCardsArriveAndTheAnswerEnds() async {
        #expect(await last(ScriptedTransport(chunks: [started, tip, finished])) == TalkAnswer(state: .done, cards: [.tip("聞く方が楽です")], call: call))
    }

    @Test func helpStaysWhenTheModelFails() async throws {
        let answer = try #require(await last(ScriptedTransport(chunks: [started, help, event(#"{"type":"RUN_ERROR"}"#)])))
        #expect(answer.state == .failed(.unavailable))
        #expect(answer.cards.count == 1)
    }

    @Test func helpStaysWhenTheLimitIsReached() async throws {
        let answer = try #require(await last(ScriptedTransport(chunks: [started, help, event(#"{"type":"RUN_ERROR","message":"limit","code":"limit"}"#)])))
        #expect(answer.state == .failed(.limited))
        #expect(answer.cards.count == 1)
    }

    @Test func aFailureSaysWhatThePersonCanDo() async {
        #expect(await last(ScriptedTransport(failure: TalkFailure.limited))?.state == .failed(.limited))
        #expect(await last(ScriptedTransport(failure: URLError(.notConnectedToInternet)))?.state == .failed(.offline))
        #expect(await last(ScriptedTransport(chunks: [started, tip], failure: URLError(.networkConnectionLost)))?.cards.count == 1)
    }

    @Test func anAnswerThatNeverEndsIsCut() async {
        #expect(await last(ScriptedTransport(chunks: [started, tip], hangs: true), sleep: { _ in })?.state == .failed(.unavailable))
    }
}
