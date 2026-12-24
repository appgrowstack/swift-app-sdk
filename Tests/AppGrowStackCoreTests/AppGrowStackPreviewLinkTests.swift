import AppEnvironment
import AppGrowStackCore
import Foundation
import RulesCore
import Testing

private let cases = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases/preview/link")

private struct LinkCase: Decodable {
    struct Expect: Decodable, Equatable {
        struct Campaign: Decodable, Equatable {
            let campaign: String
            let screen: String?
        }

        struct Experiment: Decodable, Equatable {
            let experiment: String
            let variant: String
        }

        let campaigns: [Campaign]
        let experiments: [Experiment]
    }

    let description: String
    let url: String
    let expect: Expect?
}

private let names: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: cases.path)) ?? [])
    .filter { $0.hasSuffix(".json") }.sorted()

private func sandbox() -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], installID: "a1", assignment: { nil }, storefront: { nil },
                 app: AppGrowStackApp(version: "3.3.0", build: "1", environment: AppEnvironment(reason: .simulator), lang: "ja"),
                 storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"))
}

final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [AppGrowStackPreviewLink] = []
    var links: [AppGrowStackPreviewLink] { lock.withLock { stored } }
    func add(_ link: AppGrowStackPreviewLink) { lock.withLock { stored.append(link) } }
}

struct AppGrowStackPreviewLinkTests {
    @Test func thereAreCases() {
        #expect(names.count >= 5)
    }

    @Test(arguments: names) func readsTheLinkAsTheSharedCaseSays(_ name: String) throws {
        let item = try JSONDecoder().decode(LinkCase.self, from: Data(contentsOf: cases.appending(path: name)))
        let link = AppGrowStackPreviewLink.parse(try #require(URL(string: item.url)))
        let got = link.map { link in
            LinkCase.Expect(campaigns: link.campaigns.map { .init(campaign: $0.campaign, screen: $0.screen) },
                            experiments: link.experiments.map { .init(experiment: $0.experiment, variant: $0.variant) })
        }
        #expect(got == item.expect, "\(name): \(item.description)")
    }

    @Test func onlyASandboxBuildTakesTheLinkAndTellsEveryListener() throws {
        let url = try #require(URL(string: "https://gohobishukan.com/app/preview/home-card,experiment=exp-title:bold"))
        let production = stack()
        #expect(production.handlePreview(url: url) == false)
        #expect(production.previewLink == nil)

        let s = sandbox()
        #expect(s.app.channel == "debug")
        let early = Heard()
        s.onPreview(early.add)
        #expect(s.handlePreview(url: try #require(URL(string: "https://gohobishukan.com/app/today"))) == false)
        #expect(s.handlePreview(url: url))
        let late = Heard()
        s.onPreview(late.add)
        let expected = AppGrowStackPreviewLink(campaigns: [.init(campaign: "home-card")], experiments: [.init(experiment: "exp-title", variant: "bold")])
        #expect(s.previewLink == expected)
        #expect(early.links == [expected])
        #expect(late.links == [expected])
        #expect(expected.variants == ["exp-title": "bold"])
        #expect(AppGrowStackPreviewLink.parse(payload: "experiment") == nil)
        #expect(AppGrowStackPreviewLink.parse(payload: "experiment= e1 : v1 ")?.experiments == [.init(experiment: "e1", variant: "v1")])
    }
}
