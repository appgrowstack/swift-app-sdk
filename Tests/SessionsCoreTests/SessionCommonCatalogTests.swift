import Foundation
import Testing
@testable import SessionsCore

struct SessionCommonCatalogTests {
    private static let catalogFile = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Schema/common/common.yaml")

    private static func namesInCatalog() throws -> Set<String> {
        let text = try String(contentsOf: catalogFile, encoding: .utf8)
        let prefix = "  - name: "
        return Set(text.split(separator: "\n").filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    @Test func everyCommonCatalogEventKeepsItsProps() throws {
        #expect(SessionRules.commonCatalog == (try Self.namesInCatalog()))
    }

    @Test func screenFailedKeepsItsReason() {
        let kept = SessionRules.keepProps(
            source: .common, name: "screen_failed",
            props: ["screen": .string("home_card_v1"), "reason": .string("bundle_missing")], keepProps: [:])
        #expect(kept.props["reason"] == .string("bundle_missing"))
    }
}
