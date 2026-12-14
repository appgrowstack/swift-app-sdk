import Foundation
import Testing
@testable import AppLinks

struct RouteCases: Decodable {
    struct Expected: Decodable, Equatable {
        let code: String?
        let destination: AppRouteDestination?
    }

    struct Match: Decodable {
        let description: String
        let url: String
        let expect: Expected?
    }

    struct BuildExpected: Decodable {
        let url: String?
        let problems: Int
    }

    struct Build: Decodable {
        let description: String
        let destination: AppRouteDestination
        let code: String?
        let expect: BuildExpected
    }

    struct PreviewExpected: Decodable, Equatable {
        let title: String?
        let description: String?
        let image: String?
    }

    struct Preview: Decodable {
        let description: String
        let destination: AppRouteDestination
        let override: LinkPreview?
        let expect: PreviewExpected
    }

    let webDomain: String
    let routes: [AppRoute]
    let match: [Match]
    let build: [Build]
    let preview: [Preview]

    enum CodingKeys: String, CodingKey {
        case webDomain = "web_domain"
        case routes, match, build, preview
    }

    static let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Cases/links/routes.json")

    static func load() throws -> RouteCases {
        try JSONDecoder().decode(RouteCases.self, from: Data(contentsOf: file))
    }
}

@Suite struct AppRoutesCasesTests {
    let cases: RouteCases
    let routes: AppRoutes

    init() throws {
        cases = try RouteCases.load()
        routes = AppRoutes(webDomain: cases.webDomain, routes: cases.routes)
    }

    @Test func theTableHasEveryKind() {
        #expect(cases.match.count >= 10)
        #expect(cases.build.count >= 5)
        #expect(cases.preview.count >= 4)
    }

    @Test func urlsGoToTheSameDestinationAsTheServer() throws {
        for item in cases.match {
            let got = routes.match(try #require(URL(string: item.url))).map { RouteCases.Expected(code: $0.code, destination: $0.destination) }
            #expect(got == item.expect, "\(item.description)")
        }
    }

    @Test func linksAreBuiltLikeTheServer() {
        for item in cases.build {
            #expect(routes.problems(for: item.destination).count == item.expect.problems, "\(item.description)")
            #expect(routes.url(for: item.destination, code: item.code)?.absoluteString == item.expect.url, "\(item.description)")
        }
    }

    @Test func previewsAreFilledLikeTheServer() {
        for item in cases.preview {
            let got = routes.preview(for: item.destination, override: item.override)
            #expect(RouteCases.PreviewExpected(title: got.title, description: got.description, image: got.image) == item.expect, "\(item.description)")
        }
    }

    @Test func theCustomSchemeOpensTheSameDestination() throws {
        let withScheme = AppRoutes(webDomain: cases.webDomain, scheme: "gohobi", routes: cases.routes)
        let match = withScheme.match(try #require(URL(string: "gohobi://app/habits/new/reading?c=Ab3dEf7h")))
        #expect(match?.destination == AppRouteDestination(route: "habit_template", params: ["template": "reading"]))
        #expect(match?.code == "Ab3dEf7h")
        #expect(routes.match(try #require(URL(string: "gohobi://app/rewards"))) == nil)
    }
}
