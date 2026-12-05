import Foundation

public protocol SessionClock: Sendable {
    func nowMs() -> Int
}

public struct SystemSessionClock: SessionClock {
    public init() {}
    public func nowMs() -> Int { Int((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
}

public protocol SessionIDGenerating: Sendable {
    func makeSessionID() -> String
    func makeInstallID() -> String
}

public struct RandomSessionIDs: SessionIDGenerating {
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")

    public init() {}

    public func makeSessionID() -> String {
        var generator = SystemRandomNumberGenerator()
        return "ses_" + String((0..<20).map { _ in Self.alphabet.randomElement(using: &generator)! })
    }

    public func makeInstallID() -> String { UUID().uuidString.lowercased() }
}

public struct OpenSessionRecord: Sendable, Equatable, Codable {
    public var device: SessionDevice
    public var nextSeq: Int
    public var lastKind: String
    public var lastT: Int
    public var pending: [SessionEvent]
    public var scrolls: [Scroll]
    public var foregroundMs: Int?
    public var foregroundSince: Int?

    public struct Scroll: Sendable, Equatable, Codable {
        public var screen: String
        public var list: String?
        public var maxRatio: Int
        public var maxRow: Int?
    }

    public init(device: SessionDevice, nextSeq: Int, lastKind: String, lastT: Int, pending: [SessionEvent],
                scrolls: [Scroll] = [], foregroundMs: Int? = 0, foregroundSince: Int? = 0) {
        self.device = device
        self.nextSeq = nextSeq
        self.lastKind = lastKind
        self.lastT = lastT
        self.pending = pending
        self.scrolls = scrolls
        self.foregroundMs = foregroundMs
        self.foregroundSince = foregroundSince
    }

    public func foregroundMs(at t: Int) -> Int? {
        guard let foregroundMs else { return nil }
        return foregroundMs + max(0, t - (foregroundSince ?? t))
    }
}

public struct ClosedSessionRecord: Sendable, Equatable, Codable {
    public var device: SessionDevice
    public var nextSeq: Int
    public var endT: Int
    public var reason: SessionEndReason
    public var lastKind: String?
    public var runningFlag: Bool
    public var foregroundMs: Int? = nil
}

public struct SessionStoredState: Sendable, Equatable, Codable {
    public var installID: String?
    public var hadSession: Bool
    public var running: Bool
    public var crashRecorded: Bool
    public var open: OpenSessionRecord?
    public var lastClosed: ClosedSessionRecord?
    public var outbox: [SessionBatch]
    public var recentHangs: [SessionRecentHang]?

    public init(installID: String? = nil, hadSession: Bool = false, running: Bool = false, crashRecorded: Bool = false,
                open: OpenSessionRecord? = nil, lastClosed: ClosedSessionRecord? = nil, outbox: [SessionBatch] = [],
                recentHangs: [SessionRecentHang]? = nil) {
        self.installID = installID
        self.hadSession = hadSession
        self.running = running
        self.crashRecorded = crashRecorded
        self.open = open
        self.lastClosed = lastClosed
        self.outbox = outbox
        self.recentHangs = recentHangs
    }
}

public protocol SessionStateStore: Sendable {
    func load() -> SessionStoredState?
    func save(_ state: SessionStoredState)
    func setHangMarker(_ on: Bool)
    func hangMarker() -> Bool
}

public struct FileSessionStateStore: SessionStateStore {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory.appending(path: "sessions", directoryHint: .isDirectory)
    }

    public static func standard() -> FileSessionStateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return FileSessionStateStore(directory: base)
    }

    public func load() -> SessionStoredState? {
        guard let data = try? Data(contentsOf: directory.appending(path: "state.json")) else { return nil }
        return try? JSONDecoder().decode(SessionStoredState.self, from: data)
    }

    public func save(_ state: SessionStoredState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appending(path: "state.json"), options: .atomic)
    }

    public func setHangMarker(_ on: Bool) {
        let file = directory.appending(path: "hang")
        if on {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: Data())
        } else {
            try? FileManager.default.removeItem(at: file)
        }
    }

    public func hangMarker() -> Bool { FileManager.default.fileExists(atPath: directory.appending(path: "hang").path) }
}

public struct SessionExitInfo: Sendable, Equatable {
    public var metricKitCrash: Bool
    public var exitReason: String?
    public var androidAPI: Int?

    public init(metricKitCrash: Bool = false, exitReason: String? = nil, androidAPI: Int? = nil) {
        self.metricKitCrash = metricKitCrash
        self.exitReason = exitReason
        self.androidAPI = androidAPI
    }

    public static let none = SessionExitInfo()
}
