import Foundation

public final class MediaFileStore: @unchecked Sendable {
    public static let defaultLimit = 200_000_000

    public let directory: URL
    public let limit: Int
    private let lock = NSLock()
    private let now: @Sendable () -> Date

    public init(directory: URL, limit: Int = MediaFileStore.defaultLimit, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.limit = limit
        self.now = now
    }

    public static func caches(_ name: String, limit: Int = MediaFileStore.defaultLimit, fileManager: FileManager = .default) -> MediaFileStore {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        return MediaFileStore(directory: base.appending(path: name, directoryHint: .isDirectory), limit: limit)
    }

    public func url(for name: String) -> URL? {
        let url = directory.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func touch(_ name: String) {
        guard let url = url(for: name) else { return }
        lock.withLock { try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path) }
    }

    public func write(_ data: Data, name: String) throws -> URL {
        try lock.withLock {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: name)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path)
            return url
        }
    }

    public var totalBytes: Int { files().reduce(0) { $0 + $1.bytes } }

    @discardableResult
    public func sweep(keep: Set<String>) -> [String] {
        lock.withLock {
            var stored = files()
            var total = stored.reduce(0) { $0 + $1.bytes }
            guard total > limit else { return [] }
            stored.sort { a, b in
                let aKept = keep.contains(a.name)
                let bKept = keep.contains(b.name)
                if aKept != bKept { return !aKept }
                return a.usedAt < b.usedAt
            }
            var removed: [String] = []
            for file in stored where total > limit {
                guard (try? FileManager.default.removeItem(at: directory.appending(path: file.name))) != nil else { continue }
                total -= file.bytes
                removed.append(file.name)
            }
            return removed
        }
    }

    private struct Stored {
        let name: String
        let bytes: Int
        let usedAt: Date
    }

    private func files() -> [Stored] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return Stored(name: url.lastPathComponent, bytes: values.fileSize ?? 0, usedAt: values.contentModificationDate ?? .distantPast)
        }
    }
}
