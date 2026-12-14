import Foundation
import MediaCore

final class FakeCatalogSource: MediaCatalogSource, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Result<MediaCatalogFetch, Error>]
    private(set) var etags: [String?] = []

    init(_ answers: [Result<MediaCatalogFetch, Error>]) { self.answers = answers }

    func fetch(etag: String?) async throws -> MediaCatalogFetch {
        let next = lock.withLock { () -> Result<MediaCatalogFetch, Error> in
            etags.append(etag)
            return answers.isEmpty ? .failure(Offline()) : answers.removeFirst()
        }
        return try next.get()
    }
}

final class FakeDownloader: MediaDownloader, @unchecked Sendable {
    private let lock = NSLock()
    var bodies: [URL: Data]
    private(set) var requested: [URL] = []

    init(_ bodies: [URL: Data] = [:]) { self.bodies = bodies }

    func download(_ url: URL) async throws -> Data {
        let body = lock.withLock { () -> Data? in
            requested.append(url)
            return bodies[url]
        }
        guard let body else { throw MediaDownloadFailure(status: 404) }
        return body
    }
}

final class FakePrivateURLs: MediaPrivateURLSource, @unchecked Sendable {
    private let lock = NSLock()
    let answer: Result<MediaPrivateGrant, Error>
    private(set) var asked: [[String]] = []

    init(_ answer: Result<MediaPrivateGrant, Error>) { self.answer = answer }

    func urls(for sha256s: [String]) async throws -> MediaPrivateGrant {
        lock.withLock { asked.append(sha256s) }
        return try answer.get()
    }
}

final class Recorded: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [MediaFailure] = []

    var failures: [MediaFailure] { lock.withLock { stored } }

    func add(_ failure: MediaFailure) { lock.withLock { stored.append(failure) } }
}

struct Offline: Error {}

let base = URL(string: "https://media.example.com/demo/")!

func body(_ text: String) -> (data: Data, sha: String) {
    let data = Data(text.utf8)
    return (data, MediaHash.sha256(data))
}

func catalogJSON(version: Int, media: [String: Any]) -> Data {
    let object: [String: Any] = ["schema_version": 1, "project": "demo", "version": version, "stage": "production",
                                 "base_url": base.absoluteString, "media": media]
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

func imageEntry(_ files: [(sha: String, width: Int, type: String)], prefetch: Bool = true, access: String = "public",
                when: [String: Any]? = nil) -> [String: Any] {
    var variant: [String: Any] = ["files": files.map { ["sha256": $0.sha, "type": $0.type, "bytes": 10, "width": $0.width, "height": $0.width / 2] }]
    if let when { variant["when"] = when }
    return ["kind": "image", "access": access, "prefetch": prefetch, "variants": [variant]]
}

func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "media-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
}
