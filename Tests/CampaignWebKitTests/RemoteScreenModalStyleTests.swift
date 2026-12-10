import CampaignCore
@testable import CampaignWebKit
import Testing

struct RemoteScreenModalStyleTests {
    private func style(_ kind: String, _ presentation: String?) throws -> RemoteScreenModalStyle {
        let sha = String(repeating: "a", count: 64)
        let tail = presentation.map { #","presentation":"\#($0)""# } ?? ""
        let spec = try #require(RemoteScreenSpec(id: "p1", json: ScreenJSON(string: #"{"sha256":"\#(sha)","kind":"\#(kind)"\#(tail)}"#)))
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
