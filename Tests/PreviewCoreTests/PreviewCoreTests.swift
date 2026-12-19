import Foundation
import PreviewCore
import Testing

let casesDirectory = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases")

private struct VariantCase: Decodable {
    var screen: PreviewScreenRef
    var params: [String: String]
    var experiments: [PreviewExperiment]
    var expect: [PreviewScreenChoice]
}

private func names(_ folder: String) -> [String] {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: casesDirectory.appending(path: folder).path())) ?? []
    return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
}

struct PreviewVariantCaseTests {
    @Test func everyFolderHasCases() {
        #expect(names("preview/variants").count >= 5)
    }

    @Test(arguments: names("preview/variants"))
    func choices(_ name: String) throws {
        let data = try Data(contentsOf: casesDirectory.appending(path: "preview/variants/\(name).json"))
        let c = try JSONDecoder().decode(VariantCase.self, from: data)
        #expect(PreviewScreenChoice.choices(for: c.screen, params: c.params, experiments: c.experiments) == c.expect, "\(name)")
    }
}

struct PreviewCatalogTests {
    static let json = """
    {"org":"org_self000000000000","projects":[{"project":"gamification-app","name":"ごほうび習慣","public_key":null,
    "theme_css":{"base":":root{--a:#000}","variants":{"night":":root{--a:#111}"}},
    "stages":{"sandbox":{"version":2,"campaigns":[{"id":"paywall-test","title":"t","placements":["locked_feature"],"screen":{"param":"paywall.screen"}}]},"production":null},
    "screens":[{"screen":"paywall_a","bundle":{"kind":"paywall","min_host":{"ios":"0.1.0","android":"0.1.0"},"fallback":"skip","facts":[],"sha256":"\(String(repeating: "a", count: 64))","bytes":10,"script_sha256":"\(String(repeating: "A", count: 43))="},"pattern":"paywall_plan_cards","fixture":{"region":"JP","langs":["ja"],"facts":{"n":3,"r":"靴","x":1.5,"ok":true},"products":[]},"stages":["sandbox"]}],
    "params":{"paywall.screen":"paywall_a"},
    "experiments":[{"id":"paywall-layout","variants":[{"name":"control","weight":1,"screens":{"paywall.screen":"paywall_a"}},{"name":"cards","weight":1,"screens":{"paywall.screen":"paywall_b"}}]}],
    "notices":[{"id":"winter_sale","kind":"announcement","importance":"important","text":{"ja":{"title":"冬","body":"今週"}}}]}],
    "patterns":[]}
    """

    @Test func decodesTheCatalogAndResolvesChoices() throws {
        let catalog = try PreviewCatalog.decode(Data(Self.json.utf8))
        let project = try #require(catalog.projects.first)
        #expect(project.stages[.production] == nil)
        let campaign = try #require(project.stages[.sandbox]?.campaigns.first)
        #expect(campaign.screen == .param("paywall.screen"))
        #expect(project.choices(for: campaign).map(\.screen) == ["paywall_a", "paywall_a", "paywall_b"])
        #expect(project.screens[0].stages == [.sandbox])
        #expect(project.screens[0].fixture == .object(["region": .string("JP"), "langs": .array([.string("ja")]), "facts": .object(["n": .int(3), "r": .string("靴"), "x": .double(1.5), "ok": .bool(true)]), "products": .array([])]))
        #expect(project.notices.map(\.id) == ["winter_sale"])
    }

    @Test func refusesACatalogWithoutTheRequiredFields() {
        #expect(throws: (any Error).self) { try PreviewCatalog.decode(Data(#"{"org":"o","projects":[{"project":"p"}],"patterns":[]}"#.utf8)) }
    }
}

struct PreviewThemeTests {
    @Test func replacesOnlyTheThemeBlock() throws {
        let html = "<head><style data-ags-theme>:root{--a:#fff}</style><style>p{}</style></head>"
        #expect(PreviewTheme.applying(":root{--a:#000}", to: html) == "<head><style data-ags-theme>:root{--a:#000}</style><style>p{}</style></head>")
    }

    @Test func dropsAClosingStyleTagInTheCss() {
        let html = "<style data-ags-theme></style>"
        #expect(PreviewTheme.applying(":root{}</STYLE><script>x</script>", to: html) == "<style data-ags-theme>:root{}><script>x</script></style>")
    }

    @Test func refusesHtmlWithoutTheThemeBlock() {
        #expect(PreviewTheme.applying(":root{}", to: "<style>p{}</style>") == nil)
    }

    @Test func picksTheVariantCss() {
        let theme = PreviewThemeCSS(base: "b", variants: ["night": "n"])
        #expect(PreviewTheme.css(theme, variant: nil) == "b")
        #expect(PreviewTheme.css(theme, variant: "night") == "n")
        #expect(PreviewTheme.css(theme, variant: "day") == nil)
    }
}
