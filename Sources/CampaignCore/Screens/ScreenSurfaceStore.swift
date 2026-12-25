import Foundation
import RulesCore

public protocol ScreenSurfaceStore: Sendable {
    func load() async -> Data?
    func save(_ data: Data) async
    func remove() async
}

public struct FileScreenSurfaceStore: ScreenSurfaceStore {
    public let directory: URL

    public init(directory: URL = URL.cachesDirectory) {
        self.directory = directory.appending(path: "screens", directoryHint: .isDirectory)
    }

    private var file: URL { directory.appending(path: "surfaces.json") }

    @concurrent
    public func load() async -> Data? {
        try? Data(contentsOf: file)
    }

    @concurrent
    public func save(_ data: Data) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @concurrent
    public func remove() async {
        try? FileManager.default.removeItem(at: file)
    }
}

struct ScreenSurfaceArchive: Sendable {
    struct Kept: Sendable {
        let key: String
        let screen: String
        let call: String
        let operations: [JSONValue]
    }

    static let limit = 20

    private(set) var person: String?
    private(set) var kept: [Kept] = []

    init(person: String? = nil) {
        self.person = person
    }

    init(data: Data?) {
        guard let object = data.flatMap(JSONValue.parse(_:))?.object, let person = object["person"]?.string else { return }
        self.person = person
        kept = (object["kept"]?.array ?? []).compactMap { item in
            guard let entry = item.object, let key = entry["key"]?.string, let screen = entry["screen"]?.string,
                  let call = entry["call"]?.string,
                  let operations = entry["operations"]?.array, !operations.isEmpty else { return nil }
            return Kept(key: key, screen: screen, call: call, operations: operations)
        }
    }

    var data: Data {
        JSONValue.object(["person": person.map(JSONValue.string) ?? .null, "kept": .array(kept.map { entry in
            .object(["key": .string(entry.key), "screen": .string(entry.screen), "call": .string(entry.call), "operations": .array(entry.operations)])
        })]).data()
    }

    func find(_ key: String) -> Kept? {
        kept.first { $0.key == key }
    }

    mutating func keepOnly(sha256s: Set<String>) -> Bool {
        let before = kept.count
        kept.removeAll { !sha256s.contains($0.screen) }
        return kept.count != before
    }

    mutating func keep(_ entry: Kept) {
        kept.removeAll { $0.key == entry.key }
        kept.insert(entry, at: 0)
        kept = Array(kept.prefix(Self.limit))
    }
}
