import Foundation

struct SessionDiagnosticFiles: Sendable {
    let directory: URL
    let maxFiles: Int

    static let maxFileBytes = 4 * 1024 * 1024
    private static let kept = ".json"
    private static let reading = ".reading"
    private static let sending = ".sending"
    private static let retried = ".retried"

    func recover() {
        for name in names() {
            if name.hasSuffix(Self.reading) || name.hasSuffix(Self.kept + Self.retried + Self.sending) {
                remove(name)
            } else if name.hasSuffix(Self.kept + Self.sending) {
                rename(name, to: String(name.dropLast(Self.sending.count)) + Self.retried)
            }
        }
    }

    func add(_ body: Data, id: String, atMs: Int) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? body.write(to: url("\(atMs)-\(id)\(Self.kept)"), options: .atomic)
        let waiting = waiting()
        waiting.prefix(max(0, waiting.count - maxFiles)).forEach(remove)
    }

    func waiting() -> [String] {
        names().filter { $0.hasSuffix(Self.kept) || $0.hasSuffix(Self.kept + Self.retried) }
            .sorted { (Self.addedAt($0), $0) < (Self.addedAt($1), $1) }
    }

    func read(_ name: String) -> SessionDiagnostic? {
        guard rename(name, to: name + Self.reading) else { return nil }
        let file = url(name + Self.reading)
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size <= Self.maxFileBytes,
              let data = try? Data(contentsOf: file), let diagnostic = try? SessionDiagnostic.decoded(from: data) else {
            remove(name + Self.reading)
            return nil
        }
        return diagnostic
    }

    func startSending(_ name: String) { rename(name + Self.reading, to: name + Self.sending) }

    func keepForLater(_ name: String) { rename(name + Self.sending, to: name) }

    func sent(_ name: String) { remove(name + Self.sending) }

    func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    static func addedAt(_ name: String) -> Int { Int(name.split(separator: "-").first ?? "") ?? 0 }

    static func id(_ name: String) -> String {
        name.split(separator: "-", maxSplits: 1).last.map { String($0.prefix { $0 != "." }) } ?? ""
    }

    @discardableResult
    private func rename(_ name: String, to other: String) -> Bool {
        (try? FileManager.default.moveItem(at: url(name), to: url(other))) != nil
    }

    private func url(_ name: String) -> URL { directory.appending(path: name) }

    private func names() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] }
}
