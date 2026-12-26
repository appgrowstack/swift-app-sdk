import CampaignCore
import Foundation
import RulesCore
import Testing

struct ScreenSurfaceAskTests {
    private let spec = RemoteScreenSpec(
        id: "card", sha256: String(repeating: "a", count: 64), kind: .card, facts: ["count", "name", "rate"],
        surface: ScreenSurfaceSpec(task: "week_review", send: ["count", "rate", "name", "unlisted"], privateNames: ["name", "goal"]))

    private func ask(_ facts: [String: RemoteScreenFact], lang: String = "ja") throws -> ScreenSurfaceAsk {
        try #require(ScreenSurfaceAsk(RemoteScreenRequest(screen: spec, placement: "p", facts: facts), lang: lang))
    }

    @Test func aPrivateValueNeverLeavesTheDevice() throws {
        let body = try ask(["count": .int(5), "name": .string("ひみつ"), "goal": .string("x"), "unlisted": .int(1), "other": .int(2)]).body
        #expect(body.text == #"{"input":{"facts":{"count":5},"lang":"ja","private":["name"]},"task":"week_review"}"#)
    }

    @Test func aPrivateValueTheDeviceDoesNotHaveIsNotNamed() throws {
        #expect(try ask(["count": .int(5)]).privateNames.isEmpty)
        #expect(try ask(["name": .int(5)]).privateNames.isEmpty)
    }

    @Test(arguments: ["", " ", "\n\t", "\u{3000}"])
    func aBlankPrivateValueIsNotNamed(_ blank: String) throws {
        #expect(try ask(["name": .string(blank)]).privateNames.isEmpty)
        #expect(try ask(["name": .string(blank + "a")]).privateNames == ["name"])
    }

    @Test func theKeyChangesWithWhatIsSentAndNotWithAPrivateValue() throws {
        let key = try ask(["count": .int(5), "name": .string("a")]).key
        #expect(try ask(["count": .int(5), "name": .string("b")]).key == key)
        #expect(try ask(["count": .double(5), "name": .string("a")]).key == key)
        #expect(try ask(["count": .int(6), "name": .string("a")]).key != key)
        #expect(try ask(["count": .string("5"), "name": .string("a")]).key != key)
        #expect(try ask(["count": .int(5)]).key != key)
        #expect(try ask(["count": .int(5), "name": .string("a")], lang: "en").key != key)
    }

    @Test func aScreenWithoutASurfaceAsksNothing() {
        let plain = RemoteScreenSpec(id: "card", sha256: spec.sha256, kind: .card)
        #expect(ScreenSurfaceAsk(RemoteScreenRequest(screen: plain, placement: "p"), lang: "ja") == nil)
    }

    @Test func theSurfaceIsReadFromTheBundleAndASet() throws {
        let sha = String(repeating: "a", count: 64)
        let bundle = #"{"sha256":"\#(sha)","script_sha256":"\#(scriptHash)","kind":"card","facts":["count","name"],"surface":{"task":"t","send":["count"],"private":["name"]}}"#
        let read = RemoteScreenSpec(id: "card", json: try #require(JSONValue.parse(bundle)))
        #expect(read?.surface == ScreenSurfaceSpec(task: "t", send: ["count"], privateNames: ["name"]))
    }
}
