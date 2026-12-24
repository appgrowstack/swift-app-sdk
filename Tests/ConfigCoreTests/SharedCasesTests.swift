import ConfigCore
import ConfigTesting
import ExperimentCore
import Foundation
import RulesCore
import Testing

struct SharedCasesTests {
    static let cases = casesDirectory
    static let directory = cases.appending(path: "config")

    static let names: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }()

    static func read(_ url: URL) throws -> [String: JSONValue] {
        let data = try Data(contentsOf: url)
        return try #require(JSONValue.parse(data)?.object)
    }

    static func canonical(_ value: JSONValue) -> String {
        switch value {
        case .int(let i): String(i)
        case .double(let d): d.rounded() == d && abs(d) < 1e15 ? String(Int(d)) : String(d)
        case .object(let o): "{" + o.keys.sorted().map { "\($0):\(canonical(o[$0]!))" }.joined(separator: ",") + "}"
        case .array(let a): "[" + a.map(canonical).joined(separator: ",") + "]"
        default: String(decoding: value.data(), as: UTF8.self)
        }
    }

    @Test func thereAreCases() {
        #expect(Self.names.count > 15)
    }

    @Test(arguments: names)
    func sharedCase(_ name: String) throws {
        let c = try Self.read(Self.directory.appending(path: "\(name).json"))
        let set: Data? = c["set"].map { $0.data() } ?? c["set_raw"]?.string.map { Data($0.utf8) }
        let now = try #require(c["now"]?.string.flatMap { text -> Date? in
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: text)
        })
        let person = try #require(c["person_id"]?.string)
        let a = try #require(c["assignment"]?.object)
        let assignment = ConfigAssignment(id: try #require(a["id"]?.string),
                                          source: try #require(a["source"]?.string.flatMap(AssignmentSource.init(rawValue:))))
        let session = ConfigSession(
            set: set,
            stored: c["stored_set"].map { $0.data() },
            facts: c["facts"]?.object ?? [:],
            person: person,
            assignment: assignment,
            internalDevice: c["internal"]?.bool ?? false,
            segments: Set((c["segments"]?.array ?? []).compactMap(\.string)),
            now: now
        )
        let reads = try #require(c["reads"]?.array)
        let expect = try #require(c["expect"]?.object)
        let values = try #require(expect["values"]?.array)
        #expect(reads.count == values.count)
        for (read, want) in zip(reads, values) {
            let r = try #require(read.object)
            let type = try #require(r["type"]?.string.flatMap(ConfigFlagType.init(rawValue:)))
            let key = try #require(r["key"]?.string)
            let fallback = try #require(r["fallback"])
            let got = session.read(key, as: type, fallback: fallback)
            if r["expose"]?.bool == true { session.expose(key) }
            let w = try #require(want.object)
            let wantValue = try #require(w["value"])
            #expect(got.key == w["key"]?.string, "\(name) key")
            #expect(got.value.sameValue(as: wantValue), "\(name) value \(got.value)")
            #expect(got.source.rawValue == w["source"]?.string, "\(name) source")
            #expect(got.variant == w["variant"]?.string, "\(name) variant")
        }
        let records = session.takeRecords().map { event in
            Self.canonical(.object(["name": .string(event.name), "params": .object(event.parameters)]))
        }.sorted()
        let wantRecords = (expect["records"]?.array ?? []).map(Self.canonical).sorted()
        #expect(records == wantRecords, "\(name) records")
    }
}
