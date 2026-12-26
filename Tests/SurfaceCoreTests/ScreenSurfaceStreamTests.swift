import Foundation
import RulesCore
import SurfaceCore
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
