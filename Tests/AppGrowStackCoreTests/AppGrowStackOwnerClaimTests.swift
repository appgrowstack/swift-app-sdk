import AppGrowStackCore
import Foundation
import Testing

struct AppGrowStackOwnerClaimTests {
    private let token = "Ab12Cd34Ef56Gh78Ij90Kl12Mn34Op56"

    @Test func onlyTheOwnerClaimPathOfAnHTTPSLinkCarriesAToken() {
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "https://gohobishukan.com/app/owner-claim/\(token)")!) == token)
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "https://example.com/app/owner-claim/\(token)?from=qr")!) == token)
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "http://gohobishukan.com/app/owner-claim/\(token)")!) == nil)
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "https://gohobishukan.com/app/owner-claim/short")!) == nil)
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "https://gohobishukan.com/app/owner-claim/\(token)/x")!) == nil)
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "https://gohobishukan.com/app/today")!) == nil)
        #expect(AppGrowStack.ownerClaimToken(in: URL(string: "gohobi://app/owner-claim/\(token)")!) == nil)
    }

    @Test func claimingSendsTheTokenOnceWithTheDeviceHeaders() async throws {
        let http = FakeHTTP()
        let s = stack(http: http)
        #expect(await s.claimOwner(URL(string: "https://gohobishukan.com/app/owner-claim/\(token)")!))
        let sent = try #require(http.requests.first)
        #expect(http.requests.count == 1)
        #expect(sent.url?.path == "/v1/people/me/segments")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Owner-Claim") == token)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Device") == s.deviceHash)
    }

    @Test func otherLinksSendNothingAndAFailedAnswerIsFalse() async {
        let http = FakeHTTP()
        let s = stack(http: http)
        #expect(await s.claimOwner(URL(string: "https://gohobishukan.com/app/today")!) == false)
        #expect(http.requests.isEmpty)
        http.answer = (503, "{}")
        #expect(await s.claimOwner(URL(string: "https://gohobishukan.com/app/owner-claim/\(token)")!) == false)
    }

}
