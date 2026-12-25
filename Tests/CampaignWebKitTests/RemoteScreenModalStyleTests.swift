import CampaignCore
@testable import CampaignWebKit
import RulesCore
import Testing

private let scriptHash = String(repeating: "A", count: 43) + "="

struct RemoteScreenModalStyleTests {
    private func style(_ kind: String, _ presentation: String?) throws -> RemoteScreenModalStyle {
        let sha = String(repeating: "a", count: 64)
        let tail = presentation.map { #","presentation":"\#($0)""# } ?? ""
        let spec = try #require(RemoteScreenSpec(id: "p1", json: JSONValue.parse(#"{"sha256":"\#(sha)","script_sha256":"\#(scriptHash)","kind":"\#(kind)"\#(tail)}"#) ?? .null))
        return RemoteScreenModalStyle(spec)
    }

    @Test func aPaywallFollowsItsPresentation() throws {
        #expect(try style("paywall", nil) == .fullScreen)
        #expect(try style("paywall", "full") == .fullScreen)
        #expect(try style("paywall", "sheet") == .largeSheet)
    }

    @Test func aFullscreenFollowsItsPresentation() throws {
        #expect(try style("fullscreen", nil) == .fullScreen)
        #expect(try style("fullscreen", "full") == .fullScreen)
        #expect(try style("fullscreen", "sheet") == .largeSheet)
    }

    @Test func otherKindsKeepTheirOwnStyle() throws {
        #expect(try style("sheet", nil) == .resizableSheet)
        #expect(try style("modal", "sheet") == .mediumFormSheet)
        #expect(try style("card", nil) == .pageSheet)
        #expect(try style("banner", nil) == .pageSheet)
    }
}
