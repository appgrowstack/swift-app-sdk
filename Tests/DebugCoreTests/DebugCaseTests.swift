import AppEnvironment
import DebugCore
import Foundation
import Testing

let casesDirectory = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases")

enum DebugCases {
    static func names(_ folder: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: casesDirectory.appending(path: folder).path())) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { "\(folder)/\($0.dropLast(5))" }.sorted()
    }

    static func load(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: casesDirectory.appending(path: "\(name).json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

func date(ms value: Any?) throws -> Date {
    let number = try #require(value as? NSNumber)
    return Date(timeIntervalSince1970: number.doubleValue / 1000)
}

func ms(_ date: Date) -> Int {
    Int((date.timeIntervalSince1970 * 1000).rounded())
}

struct DebugVisibilityCaseTests {
    @Test func everyCaseIsRead() {
        #expect(DebugCases.names("debug/visibility").count >= 10)
    }

    @Test(arguments: DebugCases.names("debug/visibility"))
    func visibility(_ name: String) throws {
        let json = try DebugCases.load(name)
        let reason = try #require(AppEnvironment.Reason(rawValue: json["reason"] as! String))
        let marks = Set(json["marks"] as? [String] ?? [])
        let answer = DebugVisibility.resolve(reason: reason, marks: marks)
        let expect = try #require(json["expect"] as? [String: Any])
        let groups = try #require(expect["groups"] as? [String: Bool])
        let opens = try #require(expect["opens"] as? [String: Bool])
        #expect(answer.build.rawValue == expect["build"] as? String, "\(name): build")
        for group in DebugItemGroup.allCases {
            #expect(answer.shows(group) == groups[group.rawValue], "\(name): groups.\(group.rawValue)")
        }
        #expect(answer.readsOverrides == expect["reads_overrides"] as? Bool, "\(name): reads_overrides")
        for via in DebugOpening.allCases {
            #expect(answer.opens(via) == opens[via.rawValue], "\(name): opens.\(via.rawValue)")
        }
    }
}

struct DebugClockCaseTests {
    @Test func everyCaseIsRead() {
        #expect(DebugCases.names("debug/clock").count >= 6)
    }

    @Test(arguments: DebugCases.names("debug/clock"))
    func clock(_ name: String) throws {
        let json = try DebugCases.load(name)
        let deviceNow = try date(ms: json["device_now"])
        let ops = try (json["ops"] as? [[String: Any]] ?? []).map { op -> DebugClockChange in
            if let seconds = op["add_s"] as? Int { return .add(seconds: seconds) }
            if op["set_at"] != nil { return .set(at: try date(ms: op["set_at"])) }
            return .reset
        }
        let offset = DebugClockRules.apply(ops, to: json["offset_s"] as! Int, deviceNow: deviceNow)
        let answer = DebugClockRules.answer(deviceNow: deviceNow, offset: offset, readsOverrides: json["reads_overrides"] as! Bool)
        let expect = try #require(json["expect"] as? [String: Any])
        #expect(answer.offset == expect["offset_s"] as? Int, "\(name): offset_s")
        #expect(ms(answer.now) == expect["now"] as? Int, "\(name): now")
        #expect(ms(answer.eventTime) == expect["event_time"] as? Int, "\(name): event_time")
        #expect(answer.clockOffset == expect["clock_offset_s"] as? Int, "\(name): clock_offset_s")
    }
}
