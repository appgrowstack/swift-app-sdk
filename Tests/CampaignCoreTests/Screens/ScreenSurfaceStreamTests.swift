import CampaignCore
import Foundation
import RulesCore
import Testing

private struct StreamCase {
    let chunks: [String]
    let operations: JSONValue
    let state: String
    let call: String?

    init(_ name: String) throws {
        let json = try Cases.load("surfaces/stream", name)
        chunks = try #require(json["chunks"]?.array).compactMap(\.string)
        let expect = try #require(json["expect"]?.object)
        operations = try #require(expect["operations"])
        state = try #require(expect["state"]?.string)
        call = expect["call"]?.string
    }

    func check(_ pieces: [[UInt8]], _ how: String) {
        var reader = ScreenSurfaceStreamReader()
        var got = ScreenSurface(state: .live)
        for piece in pieces { got = got.adding(reader.push(piece)) }
        got = got.adding(reader.end())
        #expect(JSONValue.array(got.operations).sameValue(as: operations), "\(how): operations")
        #expect(got.state.rawValue == state, "\(how): state")
        #expect(reader.call == call, "\(how): call")
    }
}

struct ScreenSurfaceStreamTests {
    @Test func theTableIsHere() {
        #expect(Cases.names("surfaces/stream").count == 16)
    }

    @Test(arguments: Cases.names("surfaces/stream"))
    func stream(_ name: String) throws {
        let given = try StreamCase(name)
        given.check(given.chunks.map { Array($0.utf8) }, "as given")
        given.check(given.chunks.joined().unicodeScalars.map { Array(String($0).utf8) }, "one character at a time")
        given.check(given.chunks.joined().utf8.map { [$0] }, "one byte at a time")
        given.check([Array(given.chunks.joined().utf8)], "all at once")
    }

    @Test(arguments: [2, 3, 5, 7])
    func aJapaneseCharacterCutInTheMiddleIsWhole(_ size: Int) throws {
        let given = try StreamCase("done")
        let bytes = Array(given.chunks.joined().utf8)
        given.check(stride(from: 0, to: bytes.count, by: size).map { Array(bytes[$0 ..< min($0 + size, bytes.count)]) }, "\(size) bytes")
    }

    @Test func bytesThatAreNotUTF8Fail() {
        var reader = ScreenSurfaceStreamReader()
        #expect(reader.push(Array("data: \"".utf8) + [0xFF] + Array("\"\n\n".utf8)).state == .failed)
    }

    @Test func aLineThatIsNotDataFailsTooWhenItIsNotUTF8() {
        var reader = ScreenSurfaceStreamReader()
        #expect(reader.push(Array(": ".utf8) + [0xE3, 0x81] + Array("\n".utf8)).state == .failed)
    }

    @Test func aLineOverTheLimitFailsBeforeItEnds() {
        var reader = ScreenSurfaceStreamReader()
        let longest = Array(repeating: UInt8(ascii: ":"), count: ScreenSurfaceStreamReader.maxLineBytes)
        #expect(ScreenSurfaceStreamReader.maxLineBytes == 262_144)
        #expect(reader.push(longest).state == .live)
        #expect(reader.push([UInt8(ascii: "\n")]).state == .live)
        #expect(reader.push(longest).state == .live)
        #expect(reader.push([UInt8(ascii: ":")]).state == .failed)
    }

    @Test func aStreamOverTheLimitFails() {
        var reader = ScreenSurfaceStreamReader()
        let line = Array(repeating: UInt8(ascii: ":"), count: 1023) + [UInt8(ascii: "\n")]
        #expect(ScreenSurfaceStreamReader.maxBytes == 1_048_576)
        for _ in 0..<1024 { _ = reader.push(line) }
        #expect(reader.state == .live)
        #expect(reader.push([UInt8(ascii: "\n")]).state == .failed)
    }
}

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
