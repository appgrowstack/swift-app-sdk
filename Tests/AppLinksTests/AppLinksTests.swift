import Foundation
import Testing
@testable import AppLinks

@Suite struct ShortLinkTests {
    @Test func buildsGeneratedAndNamedLinks() {
        #expect(ShortLink(domain: "gohobishukan.com", code: "Ab12Cd34")?.url.absoluteString == "https://gohobishukan.com/l/Ab12Cd34")
        #expect(ShortLink(domain: "GohobiShukan.com", code: "spring-sale")?.url.absoluteString == "https://gohobishukan.com/go/spring-sale")
        #expect(ShortLink(domain: "gohobishukan.com", code: "Ab12Cd34")?.kind == .generated)
        #expect(ShortLink(domain: "gohobishukan.com", code: "abcdefgh")?.kind == .named)
    }

    @Test func rejectsCodesOfNeitherShape() {
        #expect(ShortLink(domain: "gohobishukan.com", code: "Bad_Code") == nil)
        #expect(ShortLink(domain: "gohobishukan.com", code: "-leading") == nil)
        #expect(ShortLink(domain: "gohobishukan.com", code: "x") == nil)
        #expect(ShortLink(domain: "", code: "spring-sale") == nil)
    }

    @Test func readsLinksBackFromURLs() {
        let generated = ShortLink(url: URL(string: "https://www.gohobishukan.com/l/Ab12Cd34")!)
        #expect(generated == ShortLink(domain: "gohobishukan.com", code: "Ab12Cd34"))
        #expect(ShortLink(url: URL(string: "https://gohobishukan.com/go/spring-sale/")!)?.code == "spring-sale")
        #expect(ShortLink(url: URL(string: "https://gohobishukan.com/go/Ab12Cd34")!) == nil, "a generated code under /go/")
        #expect(ShortLink(url: URL(string: "https://gohobishukan.com/l/spring-sale")!) == nil, "a named code under /l/")
        #expect(ShortLink(url: URL(string: "http://gohobishukan.com/l/Ab12Cd34")!) == nil)
        #expect(ShortLink(url: URL(string: "https://gohobishukan.com/articles/x")!) == nil)
    }
}

@Suite struct StorePageTests {
    @Test func readsAppStoreURLs() {
        let page = StorePage(url: URL(string: "https://apps.apple.com/jp/app/gohobi/id1671700938?pt=123456&ct=xp-after-streak&mt=8")!)
        #expect(page == StorePage(appID: "1671700938", campaignToken: "xp-after-streak", providerToken: "123456"))
        #expect(StorePage(url: URL(string: "https://apps.apple.com/app/id6443590440")!)?.campaignToken == nil)
        #expect(StorePage(url: URL(string: "https://play.google.com/store/apps/details?id=com.example")!) == nil)
        #expect(StorePage(url: URL(string: "https://apps.apple.com/app/idabc")!) == nil)
    }

    @Test func roundTripsTheURL() {
        let page = StorePage(appID: "1671700938", campaignToken: "Ab12Cd34", providerToken: "123456")
        #expect(page.url.absoluteString == "https://apps.apple.com/app/id1671700938?pt=123456&ct=Ab12Cd34&mt=8")
        #expect(StorePage(url: page.url) == page)
    }
}

final class FakeStorage: AttributionStorage, @unchecked Sendable {
    var firstOpenAt: Int64?
    var openedURL: String?
    var attribution: Attribution?
    var isFinished = false
    var attempts = 0
}

final class FakeResolver: AttributionResolving, @unchecked Sendable {
    var answers: [AttributionResolution]
    private(set) var sent: [AttributionRequest] = []

    init(_ answers: [AttributionResolution]) {
        self.answers = answers
    }

    func resolve(_ request: AttributionRequest) async -> AttributionResolution {
        sent.append(request)
        return answers.isEmpty ? .retryLater : answers.removeFirst()
    }
}

struct FakeToken: AppleAdsTokenSource {
    var value: String?
    func token() async -> String? { value }
}

private let organic = Attribution(matchedBy: .organic, source: "organic")
private let link = Attribution(matchedBy: .openedURL, source: "x_post", campaign: "launch", code: "Ab12Cd34")
private let install = "3f2a9c1e-0b7d-4e55-9a10-7c3d2b1a0f99"
private let firstOpen = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
private func reporter(_ storage: FakeStorage, _ transport: FakeResolver, token: String? = nil,
                      firstOpenAt: Date? = nil, maxAttempts: Int = AttributionReporter.defaultMaxAttempts) -> AttributionReporter {
    AttributionReporter(installID: install, appVersion: "3.3.0", resolver: transport, storage: storage,
                        appleAds: FakeToken(value: token), firstOpenAt: firstOpenAt, urlGrace: .milliseconds(1),
                        maxAttempts: maxAttempts, now: { firstOpen })
}

@Suite @MainActor struct AttributionReporterTests {
    @Test func firstLaunchSendsTheOpeningURLAndTheAdsToken() async throws {
        let storage = FakeStorage()
        let transport = FakeResolver([.decided(link)])
        let r = reporter(storage, transport, token: "ads-token")
        #expect(r.isFirstLaunch)
        r.noteOpenedURL(URL(string: "https://gohobishukan.com/l/Ab12Cd34")!)
        r.noteOpenedURL(URL(string: "https://gohobishukan.com/l/Zz99Zz99")!)
        let result = await r.reportIfNeeded()
        #expect(result == Attribution(matchedBy: .openedURL, source: "x_post", campaign: "launch", code: "Ab12Cd34"))
        #expect(transport.sent == [AttributionRequest(installID: install, appVersion: "3.3.0", firstOpenAt: 1_800_000_000_000,
                                                      openedURL: "https://gohobishukan.com/l/Ab12Cd34", appleAdsToken: "ads-token")])
        #expect(storage.isFinished)
    }

    @Test func theBodyIsTheContractsShape() throws {
        let body = try JSONEncoder().encode(AttributionRequest(installID: install, appVersion: "3.3.0", firstOpenAt: 1, openedURL: "https://a.example/l/Ab12Cd34"))
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(object.keys) == ["install_id", "platform", "app_version", "first_open_at", "opened_url"])
        #expect(object["platform"] as? String == "ios")
    }

    @Test func withoutAURLItWaitsBrieflyThenReportsOrganic() async {
        let storage = FakeStorage()
        let transport = FakeResolver([.decided(organic)])
        let result = await reporter(storage, transport).reportIfNeeded()
        #expect(result?.matchedBy == .organic)
        #expect(transport.sent.first?.openedURL == nil)
        #expect(transport.sent.first?.appleAdsToken == nil)
    }

    @Test func retriesOnALaterLaunchUntilAnswered() async {
        let storage = FakeStorage()
        let transport = FakeResolver([.retryLater, .retryLater, .decided(link)])
        let first = reporter(storage, transport)
        first.noteOpenedURL(URL(string: "https://gohobishukan.com/l/Ab12Cd34")!)
        #expect(await first.reportIfNeeded() == nil)
        #expect(!storage.isFinished)

        let second = reporter(storage, transport)
        #expect(!second.isFirstLaunch)
        second.noteOpenedURL(URL(string: "https://gohobishukan.com/go/later")!)
        #expect(await second.reportIfNeeded() == nil)
        #expect(await second.reportIfNeeded()?.code == "Ab12Cd34")
        #expect(transport.sent.map(\.openedURL) == Array(repeating: "https://gohobishukan.com/l/Ab12Cd34", count: 3))
        #expect(Set(transport.sent.map(\.firstOpenAt)) == [1_800_000_000_000])

        let third = reporter(storage, transport)
        #expect(await third.reportIfNeeded()?.code == "Ab12Cd34")
        #expect(transport.sent.count == 3)
    }

    @Test func aRejectedBodyIsNotSentAgain() async {
        let storage = FakeStorage()
        let transport = FakeResolver([.rejected])
        #expect(await reporter(storage, transport).reportIfNeeded() == nil)
        #expect(storage.isFinished)
        #expect(await reporter(storage, transport).reportIfNeeded() == nil)
        #expect(transport.sent.count == 1)
    }

    @Test func givesUpAfterMaxAttemptsOfTryLater() async {
        let storage = FakeStorage()
        let transport = FakeResolver([.retryLater, .retryLater, .retryLater, .decided(link)])
        #expect(await reporter(storage, transport, maxAttempts: 3).reportIfNeeded() == nil)
        #expect(await reporter(storage, transport, maxAttempts: 3).reportIfNeeded() == nil)
        #expect(!storage.isFinished)
        #expect(await reporter(storage, transport, maxAttempts: 3).reportIfNeeded() == nil)
        #expect(storage.isFinished)
        #expect(storage.attempts == 3)
        #expect(await reporter(storage, transport, maxAttempts: 3).reportIfNeeded() == nil)
        #expect(transport.sent.count == 3)
    }

    @Test func theFirstOpenDateTheAppKnewIsSentForAPersonWhoUpdated() async {
        let storage = FakeStorage()
        let transport = FakeResolver([.decided(organic)])
        let before = Date(timeIntervalSince1970: 1_700_000_000)
        _ = await reporter(storage, transport, firstOpenAt: before).reportIfNeeded()
        #expect(transport.sent.first?.firstOpenAt == 1_700_000_000_000)
        #expect(storage.firstOpenAt == 1_700_000_000_000)

        let other = FakeStorage()
        other.firstOpenAt = 1_600_000_000_000
        _ = reporter(other, FakeResolver([]), firstOpenAt: before)
        #expect(other.firstOpenAt == 1_600_000_000_000)
    }

    @Test func theOpeningURLIsForgottenOnceDecided() async {
        let storage = FakeStorage()
        let r = reporter(storage, FakeResolver([.decided(link)]))
        r.noteOpenedURL(URL(string: "https://gohobishukan.com/l/Ab12Cd34")!)
        #expect(await r.reportIfNeeded() == link)
        #expect(storage.openedURL == nil)
        #expect(storage.attribution == link)
    }

    @Test func ignoresURLsThatAreNotHTTPS() async {
        let storage = FakeStorage()
        let r = reporter(storage, FakeResolver([]))
        r.noteOpenedURL(URL(string: "gohobi://pair/abc")!)
        #expect(storage.openedURL == nil)
    }
}

struct FakeAppleAds: AppleAdsAttributionLookup {
    var answer: Result<(Int, String), Error>
    func lookup(_ token: String) async throws -> (status: Int, body: Data) {
        let (status, body) = try answer.get()
        return (status, Data(body.utf8))
    }
}

struct Offline: Error {}

private func request(url: String? = nil, token: String? = nil) -> AttributionRequest {
    AttributionRequest(installID: install, appVersion: "3.3.0", firstOpenAt: 1, openedURL: url, appleAdsToken: token)
}

struct DeviceAttributionResolverTests {
    let resolver = DeviceAttributionResolver(domains: ["gohobishukan.com"], appleAds: FakeAppleAds(answer: .success((200, #"{"attribution":false}"#))))

    @Test func aShortLinkOnTheDomainGivesItsCodeAndUtm() async {
        #expect(await resolver.resolve(request(url: "https://www.gohobishukan.com/l/Ab12Cd34?utm_source=X%20Post&utm_campaign=Launch-1"))
            == .decided(Attribution(matchedBy: .openedURL, source: "x_post", campaign: "launch-1", code: "Ab12Cd34")))
        #expect(await resolver.resolve(request(url: "https://gohobishukan.com/go/spring-sale"))
            == .decided(Attribution(matchedBy: .openedURL, source: "short_link", code: "spring-sale")))
    }

    @Test func utmOnTheDomainIsTheSourceAndOtherHostsAreNotClues() async {
        #expect(await resolver.resolve(request(url: "https://gohobishukan.com/help/?utm_source=newsletter&utm_medium=Email"))
            == .decided(Attribution(matchedBy: .openedURL, source: "newsletter", medium: "email")))
        #expect(await resolver.resolve(request(url: "https://example.com/l/Ab12Cd34?utm_source=x")) == .decided(organic))
        #expect(await resolver.resolve(request(url: "https://gohobishukan.com/help/")) == .decided(organic))
    }

    @Test func appleAdsAnswersFromTheDevice() async {
        func with(_ answer: Result<(Int, String), Error>) -> DeviceAttributionResolver {
            DeviceAttributionResolver(domains: ["gohobishukan.com"], appleAds: FakeAppleAds(answer: answer))
        }
        #expect(await with(.success((200, #"{"attribution":true,"campaignId":1234567890}"#))).resolve(request(token: "t"))
            == .decided(Attribution(matchedBy: .appleAds, source: "apple_ads", medium: "search", campaign: "1234567890")))
        #expect(await with(.success((200, #"{"attribution":false}"#))).resolve(request(token: "t")) == .decided(organic))
        #expect(await with(.success((400, ""))).resolve(request(token: "t")) == .decided(organic))
        #expect(await with(.success((404, ""))).resolve(request(token: "t")) == .retryLater)
        #expect(await with(.failure(Offline())).resolve(request(token: "t")) == .retryLater)
    }

    @Test func theOpeningURLComesBeforeAppleAds() async {
        let both = DeviceAttributionResolver(domains: ["gohobishukan.com"], appleAds: FakeAppleAds(answer: .success((200, #"{"attribution":true,"campaignId":1}"#))))
        #expect(await both.resolve(request(url: "https://gohobishukan.com/l/Ab12Cd34", token: "t"))
            == .decided(Attribution(matchedBy: .openedURL, source: "short_link", code: "Ab12Cd34")))
    }

    @Test func valuesAreNormalizedLikeTheServer() {
        #expect(DeviceAttributionResolver.norm("  X Post!! ", max: 40, hyphen: false) == "x_post")
        #expect(DeviceAttributionResolver.norm("a_ b", max: 40, hyphen: false) == "a__b")
        #expect(DeviceAttributionResolver.norm("Spring-Sale", max: 40, hyphen: true) == "spring-sale")
        #expect(DeviceAttributionResolver.norm("Spring-Sale", max: 40, hyphen: false) == "spring_sale")
        #expect(DeviceAttributionResolver.norm("!!!", max: 40, hyphen: false) == nil)
    }
}
