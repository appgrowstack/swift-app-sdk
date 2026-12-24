import AnalyticsCore
import Foundation
import SetupAppGrowStack
import Testing

struct EventKindCatalogTests {
    private struct Entry {
        var name: String
        var values: [String: String] = [:]
    }

    private static func sentBySDK() throws -> [Entry] {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Schema/common/common.yaml")
        var entries: [Entry] = []
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("  - name: ") {
                entries.append(Entry(name: String(line.dropFirst("  - name: ".count))))
            } else if line.hasPrefix("    "), !line.hasPrefix("     "), let colon = line.firstIndex(of: ":"), !entries.isEmpty {
                entries[entries.count - 1].values[line[..<colon].trimmingCharacters(in: .whitespaces)] =
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return entries.filter { $0.values["sent_by"] == "sdk" }
    }

    @Test func everyEventOfTheSDKHasTheKindOfTheCatalog() throws {
        let entries = try Self.sentBySDK()
        #expect(entries.count > 20)
        for entry in entries {
            #expect("\(AppGrowStackEventKinds.kind(of: entry.name))" == entry.values["kind"], "\(entry.name)")
            #expect(entry.values["dedup"] == "always", "\(entry.name)")
        }
    }
}
