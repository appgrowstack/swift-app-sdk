import Foundation
import RulesCore
import Testing

enum TalkCases {
    static func url(_ folder: String) -> URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases/\(folder)")
    }

    static func names(_ folder: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: url(folder).path())) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    static func load(_ folder: String, _ name: String) throws -> [String: JSONValue] {
        try #require(JSONValue.parse(Data(contentsOf: url(folder).appending(path: "\(name).json")))?.object)
    }
}
