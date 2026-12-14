import Foundation

extension MediaFailureReason: Error {}

public final class MediaLibrary: @unchecked Sendable {
    private static let currentLock = NSLock()
    nonisolated(unsafe) private static var installed: MediaLibrary?

    public static var current: MediaLibrary? {
        get { currentLock.withLock { installed } }
        set { currentLock.withLock { installed = newValue } }
    }

    public static let grantMargin: TimeInterval = 30

    private let source: any MediaCatalogSource
    private let storage: any MediaCatalogStorage
    public let files: MediaFileStore
    private let downloader: any MediaDownloader
    private let privateURLs: (any MediaPrivateURLSource)?
    private let context: @Sendable () -> MediaContext
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone
    private let record: @Sendable (MediaFailure) -> Void
    private let lock = NSLock()
    private var active: MediaCatalog?
    private var reported: Set<MediaFailure> = []
    private var grants: [String: (url: URL, until: Date)] = [:]
    private var inflight: [String: Task<Result<URL, MediaFailureReason>, Never>] = [:]

    public init(
        source: any MediaCatalogSource,
        storage: any MediaCatalogStorage,
        files: MediaFileStore,
        downloader: any MediaDownloader = URLSessionMediaDownloader(),
        privateURLs: (any MediaPrivateURLSource)? = nil,
        timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        context: @escaping @Sendable () -> MediaContext,
        record: @escaping @Sendable (MediaFailure) -> Void
    ) {
        self.source = source
        self.storage = storage
        self.files = files
        self.downloader = downloader
        self.privateURLs = privateURLs
        self.timeZone = timeZone
        self.now = now
        self.context = context
        self.record = record
        active = storage.load().flatMap { MediaCatalog.decode($0.data) }
    }

    public var catalog: MediaCatalog? { lock.withLock { active } }

    public var catalogVersion: Int { catalog?.version ?? 0 }

    public var country: String? { storage.country }

    @discardableResult
    public func refresh() async -> Bool {
        let saved = storage.load()
        let fetched: MediaCatalogFetch
        do {
            fetched = try await source.fetch(etag: saved?.etag)
        } catch {
            return false
        }
        switch fetched {
        case .notModified(let country):
            if let country { storage.country = country }
            if let catalog = saved.flatMap({ MediaCatalog.decode($0.data) }) { await prefetch(catalog) }
            return false
        case .fetched(let data, let etag, let country):
            guard let catalog = MediaCatalog.decode(data) else { return false }
            storage.save(MediaSavedCatalog(data: data, etag: etag))
            if let country { storage.country = country }
            let keep = lock.withLock { () -> Set<String> in
                if active == nil { active = catalog }
                return catalog.fileNames.union(active?.fileNames ?? [])
            }
            files.sweep(keep: keep)
            await prefetch(catalog)
            return true
        }
    }

    public func prefetch() async {
        guard let catalog = storage.load().flatMap({ MediaCatalog.decode($0.data) }) ?? self.catalog else { return }
        await prefetch(catalog)
    }

    public func cleanUp() {
        let keep = (catalog?.fileNames ?? []).union(storage.load().flatMap { MediaCatalog.decode($0.data) }?.fileNames ?? [])
        files.sweep(keep: keep)
    }

    public func device(appearance: MediaAppearance? = nil, displayWidth: Double? = nil, scale: Double? = nil) -> MediaDevice {
        let context = context()
        return MediaDevice(today: today(), lang: context.lang, country: storage.country, segments: context.segments, platform: context.platform,
                           appearance: appearance ?? context.appearance, avif: context.avif, scale: scale ?? context.scale, displayWidth: displayWidth)
    }

    public func entry(_ key: String) -> MediaEntry? { catalog?.media[key] }

    public func pick(_ key: String, kind: MediaKind? = nil, appearance: MediaAppearance? = nil, displayWidth: Double? = nil,
                     scale: Double? = nil) -> Result<MediaPick, MediaFailureReason> {
        resolve(key, kind: kind, device: device(appearance: appearance, displayWidth: displayWidth, scale: scale), in: catalog).map(\.pick)
    }

    public func cachedFile(_ key: String, kind: MediaKind? = nil, appearance: MediaAppearance? = nil, displayWidth: Double? = nil,
                           scale: Double? = nil) -> URL? {
        guard case .success(let found) = resolve(key, kind: kind, device: device(appearance: appearance, displayWidth: displayWidth, scale: scale), in: catalog)
        else { return nil }
        return stored(found.pick, in: found.entry)
    }

    public func file(_ key: String, kind: MediaKind? = nil, appearance: MediaAppearance? = nil, displayWidth: Double? = nil,
                     scale: Double? = nil) async -> MediaResult {
        let catalog = self.catalog
        let version = catalog?.version ?? 0
        switch resolve(key, kind: kind, device: device(appearance: appearance, displayWidth: displayWidth, scale: scale), in: catalog) {
        case .failure(let reason):
            report(key, reason, version)
            return .fallback(reason)
        case .success(let found):
            if let url = stored(found.pick, in: found.entry) { return .file(url) }
            switch await fetch(found.pick.file, entry: found.entry, catalog: catalog!) {
            case .success(let url): return .file(url)
            case .failure(let reason):
                report(key, reason, version)
                return .fallback(reason)
            }
        }
    }

    private struct Found {
        let entry: MediaEntry
        let pick: MediaPick
    }

    private func resolve(_ key: String, kind: MediaKind?, device: MediaDevice, in catalog: MediaCatalog?) -> Result<Found, MediaFailureReason> {
        guard let entry = catalog?.media[key] else { return .failure(.unknownKey) }
        if let kind, kind != entry.kind { return .failure(.kindMismatch) }
        guard let pick = MediaPicker.pick(entry, device: device) else { return .failure(.noVariant) }
        return .success(Found(entry: entry, pick: pick))
    }

    private func stored(_ pick: MediaPick, in entry: MediaEntry) -> URL? {
        let wanted = pick.file.width ?? 0
        let larger = entry.variants[pick.variant].files
            .filter { $0.type == pick.file.type && $0.sha256 != pick.file.sha256 && ($0.width ?? 0) >= wanted }
            .sorted { ($0.width ?? 0) < ($1.width ?? 0) }
        for file in [pick.file] + larger {
            guard let name = file.fileName, let url = files.url(for: name) else { continue }
            files.touch(name)
            return url
        }
        return nil
    }

    private func prefetch(_ catalog: MediaCatalog) async {
        let device = device(displayWidth: nil)
        for key in catalog.media.keys.sorted() {
            guard let entry = catalog.media[key], entry.prefetch, entry.access == .public,
                  let pick = MediaPicker.pick(entry, device: device), stored(pick, in: entry) == nil else { continue }
            _ = await fetch(pick.file, entry: entry, catalog: catalog)
        }
    }

    private func fetch(_ file: MediaFile, entry: MediaEntry, catalog: MediaCatalog) async -> Result<URL, MediaFailureReason> {
        guard let name = file.fileName else { return .failure(.downloadFailed) }
        if let url = files.url(for: name) {
            files.touch(name)
            return .success(url)
        }
        let task = lock.withLock { () -> Task<Result<URL, MediaFailureReason>, Never> in
            if let running = inflight[file.sha256] { return running }
            let started = Task { await self.download(file, name: name, entry: entry, catalog: catalog) }
            inflight[file.sha256] = started
            return started
        }
        let result = await task.value
        lock.withLock { inflight[file.sha256] = nil }
        return result
    }

    private func download(_ file: MediaFile, name: String, entry: MediaEntry, catalog: MediaCatalog) async -> Result<URL, MediaFailureReason> {
        let url: URL
        switch entry.access {
        case .public:
            guard let publicURL = catalog.url(of: file, in: entry) else { return .failure(.downloadFailed) }
            url = publicURL
        case .premium:
            switch await privateURL(file.sha256) {
            case .success(let signed): url = signed
            case .failure(let reason): return .failure(reason)
            }
        }
        guard let data = try? await downloader.download(url) else { return .failure(.downloadFailed) }
        guard MediaHash.sha256(data) == file.sha256 else { return .failure(.hashMismatch) }
        guard let saved = try? files.write(data, name: name) else { return .failure(.downloadFailed) }
        return .success(saved)
    }

    private func privateURL(_ sha256: String) async -> Result<URL, MediaFailureReason> {
        guard let privateURLs else { return .failure(.notEntitled) }
        let current = now()
        if let grant = lock.withLock({ grants[sha256] }), grant.until.timeIntervalSince(current) > Self.grantMargin { return .success(grant.url) }
        do {
            let grant = try await privateURLs.urls(for: [sha256])
            lock.withLock { for (key, url) in grant.urls { grants[key] = (url, grant.until) } }
            guard let url = grant.urls[sha256] else { return .failure(.notEntitled) }
            return .success(url)
        } catch MediaPrivateURLError.notEntitled {
            return .failure(.notEntitled)
        } catch {
            return .failure(.downloadFailed)
        }
    }

    private func report(_ key: String, _ reason: MediaFailureReason, _ version: Int) {
        let failure = MediaFailure(key: key, reason: reason, catalogVersion: version)
        guard lock.withLock({ reported.insert(failure).inserted }) else { return }
        record(failure)
    }

    private func today() -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: now())
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }
}
