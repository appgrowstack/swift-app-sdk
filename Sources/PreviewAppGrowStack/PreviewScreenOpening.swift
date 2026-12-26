import Foundation
import PreviewCore
import CampaignCore
#if canImport(WebKit)
import CampaignWebKit
import SurfaceCore
#endif

public struct PreviewScreenOpening: Sendable {
    public let request: RemoteScreenRequest
    public let bundles: RemoteScreenBundles
    public let fixture: RemoteScreenFixture
    public let lang: String

    public init(spec: RemoteScreenSpec, bundles: RemoteScreenBundles, fixture: RemoteScreenFixture, lang: String) {
        self.request = Self.request(spec, fixture: fixture)
        self.bundles = bundles
        self.fixture = fixture
        self.lang = Self.lang(lang, fixture: fixture)
    }

    public var purchasing: RemoteScreenFixturePurchasing { RemoteScreenFixturePurchasing(fixture: fixture) }

    public var setup: RemoteScreenHostSetup {
        var setup = RemoteScreenFixtureSetup.setup(screen: request.screen.id, sha256: request.screen.sha256, kind: request.screen.kind,
                                                   fixture: fixture, lang: lang)
        setup.surface = request.surface
        return setup
    }

    public static func lang(_ preferred: String, fixture: RemoteScreenFixture) -> String {
        fixture.langs.contains(preferred) ? preferred : fixture.langs.first ?? preferred
    }

    public static func request(_ spec: RemoteScreenSpec, fixture: RemoteScreenFixture) -> RemoteScreenRequest {
        let shown = RemoteScreenSpec(id: spec.id, sha256: spec.sha256, kind: spec.kind, minHost: spec.minHost, fallback: .skip,
                                     facts: fixture.facts.keys.sorted(), swipeToClose: spec.swipeToClose, presentation: spec.presentation,
                                     bytes: spec.bytes, scriptSHA256: spec.scriptSHA256, close: spec.close)
        return RemoteScreenRequest(screen: shown, screens: [shown.id: shown], placement: RemoteScreenFixtureSetup.placement,
                                   campaign: RemoteScreenFixtureSetup.placement, setVersion: 0, facts: fixture.facts,
                                   inlineHeight: RemoteScreenFixtureSetup.isInline(shown.kind) ? RemoteScreenFixtureSetup.inlineHeight : nil,
                                   surface: fixture.surface ?? spec.surface.map { _ in ScreenSurface(state: .failed) })
    }

    #if canImport(WebKit)
    @MainActor
    public func host() -> RemoteScreenHost {
        RemoteScreenHost(bundles: bundles, purchasing: purchasing, lang: lang, region: fixture.region, record: PreviewAppGrowStack.discard)
    }
    #endif
}

extension PreviewAppGrowStack {
    public func opening(_ screen: PreviewScreen, in project: PreviewProject, lang: String) async throws -> PreviewScreenOpening {
        guard let publicKey = project.publicKey, let spec = PreviewScreenMapping.spec(screen),
              let fixture = PreviewScreenMapping.fixture(screen.fixture) else { throw PreviewFailure.malformed }
        let bundles = RemoteScreenBundles(fetcher: bundleFetcher(publicKey: publicKey), store: PreviewBundleStore())
        guard await bundles.prefetch([spec]).contains(spec.sha256) else { throw PreviewFailure.mismatch }
        return PreviewScreenOpening(spec: spec, bundles: bundles, fixture: fixture, lang: lang)
    }

    public func opening(_ pattern: PreviewPattern, example: PreviewPattern.Example, css: String?, lang: String) async throws -> PreviewScreenOpening {
        guard let base = PreviewScreenMapping.spec(pattern), let fixture = PreviewScreenMapping.fixture(example.fixture) else {
            throw PreviewFailure.malformed
        }
        let html = themed(try await self.pattern(pattern), css: css)
        let sha256 = RemoteScreenBundles.sha256(html)
        let store = PreviewBundleStore()
        store.save(html, sha256: sha256)
        let spec = RemoteScreenSpec(id: base.id, sha256: sha256, kind: base.kind, minHost: base.minHost, bytes: html.count,
                                    scriptSHA256: base.scriptSHA256)
        return PreviewScreenOpening(spec: spec, bundles: RemoteScreenBundles(fetcher: PreviewHeldBundles(), store: store), fixture: fixture,
                                    lang: lang)
    }
}

final class PreviewBundleStore: RemoteScreenBundleStore, @unchecked Sendable {
    private let lock = NSLock()
    private var bundles: [String: Data] = [:]

    func load(sha256: String) -> Data? { lock.withLock { bundles[sha256] } }
    func save(_ data: Data, sha256: String) { lock.withLock { bundles[sha256] = data } }
    func prune(keeping keep: Set<String>) { lock.withLock { bundles = bundles.filter { keep.contains($0.key) } } }
}

struct PreviewHeldBundles: RemoteScreenBundleFetching {
    func fetch(sha256: String) async throws -> Data { throw PreviewFailure.mismatch }
}
