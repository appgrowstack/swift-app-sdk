import Foundation
import MediaCore
import Testing

struct MediaLibraryTests {
    let small = body("small")
    let large = body("large")
    let dark = body("dark")
    let directory = temporaryDirectory()

    func library(source: FakeCatalogSource, storage: MemoryMediaCatalogStorage = MemoryMediaCatalogStorage(), downloader: FakeDownloader,
                 privateURLs: (any MediaPrivateURLSource)? = nil, recorded: Recorded = Recorded(), limit: Int = 1_000_000) -> MediaLibrary {
        MediaLibrary(source: source, storage: storage, files: MediaFileStore(directory: directory, limit: limit), downloader: downloader,
                     privateURLs: privateURLs, timeZone: TimeZone(identifier: "UTC")!, now: { Date(timeIntervalSince1970: 1_800_000_000) },
                     context: { MediaContext(lang: "ja", platform: "ios", scale: 2) }, record: recorded.add)
    }

    var heroCatalog: Data {
        catalogJSON(version: 3, media: ["home.hero": imageEntry([(small.sha, 686, "image/avif"), (large.sha, 1029, "image/avif")])])
    }

    @Test func theFirstFetchIsUsedAtOnceAndPrefetchesTheLargestFile() async throws {
        let downloader = FakeDownloader([base.appending(path: "\(large.sha).avif"): large.data])
        let storage = MemoryMediaCatalogStorage()
        let media = library(source: FakeCatalogSource([.success(.fetched(heroCatalog, etag: "\"v3-production\"", country: "JP"))]),
                            storage: storage, downloader: downloader)
        #expect(media.catalog == nil)
        #expect(await media.refresh())
        #expect(media.catalogVersion == 3)
        #expect(media.country == "JP")
        #expect(storage.load()?.etag == "\"v3-production\"")
        #expect(downloader.requested == [base.appending(path: "\(large.sha).avif")])

        let url = try #require(await media.file("home.hero", kind: .image, displayWidth: 343, scale: 2).url)
        #expect(url.lastPathComponent == "\(large.sha).avif")
        #expect(downloader.requested.count == 1)
    }

    @Test func aSavedCatalogStaysForThisLaunchAndTheNewOneWaits() async {
        let old = catalogJSON(version: 1, media: [:])
        let storage = MemoryMediaCatalogStorage(catalog: MediaSavedCatalog(data: old, etag: "\"v1\""))
        let source = FakeCatalogSource([.success(.fetched(heroCatalog, etag: "\"v3\"", country: "US")), .success(.notModified(country: "JP"))])
        let media = library(source: source, storage: storage, downloader: FakeDownloader())
        #expect(await media.refresh())
        #expect(media.catalogVersion == 1)
        #expect(await media.refresh() == false)
        #expect(source.etags == ["\"v1\"", "\"v3\""])
        #expect(media.country == "JP")
        let next = library(source: FakeCatalogSource([]), storage: storage, downloader: FakeDownloader())
        #expect(next.catalogVersion == 3)
    }

    @Test func theFallbackReasonsAreRecordedOncePerLaunch() async {
        let catalog = catalogJSON(version: 4, media: [
            "home.hero": imageEntry([(small.sha, 686, "image/avif")], prefetch: false),
            "home.dark_only": imageEntry([(dark.sha, 686, "image/avif")], prefetch: false, when: ["appearance": "dark"]),
        ])
        let recorded = Recorded()
        let media = library(source: FakeCatalogSource([.success(.fetched(catalog, etag: nil, country: nil))]), downloader: FakeDownloader(), recorded: recorded)
        await media.refresh()
        #expect(await media.file("home.missing") == .fallback(.unknownKey))
        #expect(await media.file("home.missing") == .fallback(.unknownKey))
        #expect(await media.file("home.hero", kind: .lottie) == .fallback(.kindMismatch))
        #expect(await media.file("home.dark_only", appearance: .light) == .fallback(.noVariant))
        #expect(await media.file("home.hero") == .fallback(.downloadFailed))
        #expect(recorded.failures.map(\.reason) == [.unknownKey, .kindMismatch, .noVariant, .downloadFailed])
        #expect(recorded.failures.first?.props == ["key": "home.missing", "reason": "unknown_key", "catalog_version": "4"])
    }

    @Test func aFileWithTheWrongHashIsNotKept() async {
        let catalog = catalogJSON(version: 1, media: ["home.hero": imageEntry([(small.sha, 686, "image/avif")], prefetch: false)])
        let downloader = FakeDownloader([base.appending(path: "\(small.sha).avif"): Data("tampered".utf8)])
        let recorded = Recorded()
        let media = library(source: FakeCatalogSource([.success(.fetched(catalog, etag: nil, country: nil))]), downloader: downloader, recorded: recorded)
        await media.refresh()
        #expect(await media.file("home.hero") == .fallback(.hashMismatch))
        #expect(media.files.url(for: "\(small.sha).avif") == nil)
        #expect(recorded.failures.map(\.reason) == [.hashMismatch])
    }

    @Test func premiumFilesUseTheSignedURLUntilItIsAboutToExpire() async {
        let catalog = catalogJSON(version: 1, media: ["sound.rain": [
            "kind": "audio", "access": "premium", "prefetch": true,
            "variants": [["files": [["sha256": small.sha, "type": "audio/mp4", "bytes": 5, "duration_ms": 1000]]]],
        ]])
        let signed = URL(string: "https://api.example.com/v1/media/private/pk/\(small.sha)?until=1&sig=ab")!
        let privateURLs = FakePrivateURLs(.success(MediaPrivateGrant(urls: [small.sha: signed], until: Date(timeIntervalSince1970: 1_800_000_900))))
        let downloader = FakeDownloader([signed: small.data])
        let media = library(source: FakeCatalogSource([.success(.fetched(catalog, etag: nil, country: nil))]), downloader: downloader, privateURLs: privateURLs)
        await media.refresh()
        #expect(privateURLs.asked.isEmpty)
        let url = await media.file("sound.rain", kind: .audio).url
        #expect(url?.lastPathComponent == "\(small.sha).m4a")
        #expect(privateURLs.asked == [[small.sha]])
        #expect(downloader.requested == [signed])
    }

    @Test func premiumFilesWithoutEntitlementFallBack() async {
        let catalog = catalogJSON(version: 2, media: ["sound.rain": [
            "kind": "audio", "access": "premium", "prefetch": false,
            "variants": [["files": [["sha256": small.sha, "type": "audio/mp4", "bytes": 5]]]],
        ]])
        let recorded = Recorded()
        let withoutToken = library(source: FakeCatalogSource([.success(.fetched(catalog, etag: nil, country: nil))]), downloader: FakeDownloader(), recorded: recorded)
        await withoutToken.refresh()
        #expect(await withoutToken.file("sound.rain") == .fallback(.notEntitled))
        let refused = library(source: FakeCatalogSource([.success(.fetched(catalog, etag: nil, country: nil))]), downloader: FakeDownloader(),
                              privateURLs: FakePrivateURLs(.failure(MediaPrivateURLError.notEntitled)), recorded: recorded)
        await refused.refresh()
        #expect(await refused.file("sound.rain") == .fallback(.notEntitled))
    }

    @Test func theCacheDropsFilesOutsideTheCatalogFirst() throws {
        let store = MediaFileStore(directory: directory, limit: 10, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        _ = try store.write(Data(count: 6), name: "kept.avif")
        _ = try store.write(Data(count: 6), name: "old.avif")
        #expect(store.sweep(keep: ["kept.avif"]) == ["old.avif"])
        #expect(store.url(for: "kept.avif") != nil)
        #expect(store.sweep(keep: []) == [])
    }

    @Test func aLargerCachedFileOfTheSameVariantIsReused() async throws {
        let downloader = FakeDownloader([base.appending(path: "\(large.sha).avif"): large.data])
        let media = library(source: FakeCatalogSource([.success(.fetched(heroCatalog, etag: nil, country: nil))]), downloader: downloader)
        await media.refresh()
        let cached = media.cachedFile("home.hero", displayWidth: 300, scale: 2)
        #expect(cached?.lastPathComponent == "\(large.sha).avif")
        #expect(downloader.requested.count == 1)
    }
}
