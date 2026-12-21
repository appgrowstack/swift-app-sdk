import Foundation

public struct SessionLaunchGuard: Sendable {
    public static let unfinishedLimit = 2
    public static let settleMs = 5000

    public let version: String
    public let file: URL

    public init(directory: URL, version: String) {
        self.version = version
        file = directory.appending(path: "sessions/launch", directoryHint: .notDirectory)
    }

    public func begin() -> Bool {
        let unfinished = unfinishedLaunches
        guard unfinished < Self.unfinishedLimit else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("\(unfinished + 1)\n\(version)".utf8).write(to: file, options: .atomic)
        return true
    }

    public func finish() {
        try? FileManager.default.removeItem(at: file)
    }

    public var unfinishedLaunches: Int {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return 0 }
        let parts = text.split(separator: "\n", maxSplits: 1)
        guard parts.count == 2, parts[1] == version, let count = Int(parts[0]) else { return 0 }
        return max(0, count)
    }
}
