import Foundation

public struct SessionDiagnosticType: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(_ kind: SessionDiagnostic.Kind) { self.init(rawValue: kind.rawValue) }

    public static let hang = SessionDiagnosticType(.hang)
    public static let cpuException = SessionDiagnosticType(.cpuException)
    public static let launch = SessionDiagnosticType(.launch)
    public static let crash = SessionDiagnosticType(rawValue: "crash")

    public var kind: SessionDiagnostic.Kind? { SessionDiagnostic.Kind(rawValue: rawValue) }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public struct SessionDiagnostic: Sendable, Equatable {
    public static let emptyStack = Data(#"{"callStacks":[]}"#.utf8)

    public enum Kind: String, Sendable, Codable, CaseIterable {
        case hang
        case cpuException = "cpu_exception"
        case launch
    }

    public enum StackTrim: String, Sendable, Codable {
        case none
        case attributedThread = "attributed_thread"
        case dropped
    }

    public var id: String
    public var type: SessionDiagnosticType
    public var kind: Kind {
        get { type.kind ?? .hang }
        set { type = SessionDiagnosticType(newValue) }
    }
    public var installID: String
    public var platform: SessionPlatform
    public var appVersion: String
    public var build: String
    public var osVersion: String
    public var deviceModel: String
    public var sdkVersion: String
    public var appBinary: String?
    public var periodFrom: Int
    public var periodTo: Int
    public var durationMs: Int?
    public var sampledMs: Int?
    public var sessionID: String?
    public var hangT: Int?
    public var stackTrim: StackTrim
    public var stack: Data
    public var meta: [String: SessionValue]?

    public init(id: String, kind: Kind, installID: String, platform: SessionPlatform = .ios, appVersion: String, build: String,
                osVersion: String, deviceModel: String, sdkVersion: String = SessionsSDK.version, appBinary: String? = nil,
                periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil, sessionID: String? = nil,
                hangT: Int? = nil, stackTrim: StackTrim = .none, stack: Data, meta: [String: SessionValue]? = nil) {
        self.init(id: id, type: SessionDiagnosticType(kind), installID: installID, platform: platform, appVersion: appVersion, build: build,
                  osVersion: osVersion, deviceModel: deviceModel, sdkVersion: sdkVersion, appBinary: appBinary,
                  periodFrom: periodFrom, periodTo: periodTo, durationMs: durationMs, sampledMs: sampledMs, sessionID: sessionID,
                  hangT: hangT, stackTrim: stackTrim, stack: stack, meta: meta)
    }

    public init(id: String, type: SessionDiagnosticType, installID: String, platform: SessionPlatform = .ios, appVersion: String, build: String,
                osVersion: String, deviceModel: String, sdkVersion: String = SessionsSDK.version, appBinary: String? = nil,
                periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil, sessionID: String? = nil,
                hangT: Int? = nil, stackTrim: StackTrim = .none, stack: Data, meta: [String: SessionValue]? = nil) {
        self.id = id
        self.type = type
        self.installID = installID
        self.platform = platform
        self.appVersion = appVersion
        self.build = build
        self.osVersion = osVersion
        self.deviceModel = deviceModel
        self.sdkVersion = sdkVersion
        self.appBinary = appBinary
        self.periodFrom = periodFrom
        self.periodTo = periodTo
        self.durationMs = durationMs
        self.sampledMs = sampledMs
        self.sessionID = sessionID
        self.hangT = hangT
        self.stackTrim = stackTrim
        self.stack = stack
        self.meta = meta
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var body = try encoder.encode(SessionDiagnosticEnvelope(diagnostic: self))
        body.removeLast()
        body.append(Data(#","stack":"#.utf8))
        body.append(stack)
        body.append(Data("}".utf8))
        return body
    }

    public static func decoded(from data: Data) throws -> SessionDiagnostic {
        let body = SessionJSONBytes(data)
        guard let members = body.document(), let stack = body.member("stack", in: members) else { throw SessionDiagnosticUnreadable() }
        let envelope = body.joined(members, replacing: "stack", with: nil)
        var diagnostic = try JSONDecoder().decode(SessionDiagnosticEnvelope.self, from: envelope).diagnostic
        diagnostic.stack = Data(body.bytes[stack])
        return diagnostic
    }
}

struct SessionDiagnosticUnreadable: Error {}

struct SessionDiagnosticEnvelope: Codable {
    var diagnostic: SessionDiagnostic

    enum CodingKeys: String, CodingKey {
        case id, platform, build, meta
        case type = "kind"
        case installID = "install_id"
        case appVersion = "app_version"
        case osVersion = "os_version"
        case deviceModel = "device_model"
        case sdkVersion = "sdk_version"
        case appBinary = "app_binary"
        case periodFrom = "period_from"
        case periodTo = "period_to"
        case durationMs = "duration_ms"
        case sampledMs = "sampled_ms"
        case sessionID = "session_id"
        case hangT = "hang_t"
        case stackTrim = "stack_trim"
    }

    init(diagnostic: SessionDiagnostic) { self.diagnostic = diagnostic }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diagnostic = SessionDiagnostic(
            id: try c.decode(String.self, forKey: .id), type: try c.decode(SessionDiagnosticType.self, forKey: .type),
            installID: try c.decode(String.self, forKey: .installID), platform: try c.decode(SessionPlatform.self, forKey: .platform),
            appVersion: try c.decode(String.self, forKey: .appVersion), build: try c.decode(String.self, forKey: .build),
            osVersion: try c.decode(String.self, forKey: .osVersion), deviceModel: try c.decode(String.self, forKey: .deviceModel),
            sdkVersion: try c.decode(String.self, forKey: .sdkVersion), appBinary: try c.decodeIfPresent(String.self, forKey: .appBinary),
            periodFrom: try c.decode(Int.self, forKey: .periodFrom), periodTo: try c.decode(Int.self, forKey: .periodTo),
            durationMs: try c.decodeIfPresent(Int.self, forKey: .durationMs), sampledMs: try c.decodeIfPresent(Int.self, forKey: .sampledMs),
            sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID), hangT: try c.decodeIfPresent(Int.self, forKey: .hangT),
            stackTrim: try c.decode(SessionDiagnostic.StackTrim.self, forKey: .stackTrim), stack: SessionDiagnostic.emptyStack,
            meta: try c.decodeIfPresent([String: SessionValue].self, forKey: .meta))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(diagnostic.id, forKey: .id)
        try c.encode(diagnostic.type, forKey: .type)
        try c.encode(diagnostic.installID, forKey: .installID)
        try c.encode(diagnostic.platform, forKey: .platform)
        try c.encode(diagnostic.appVersion, forKey: .appVersion)
        try c.encode(diagnostic.build, forKey: .build)
        try c.encode(diagnostic.osVersion, forKey: .osVersion)
        try c.encode(diagnostic.deviceModel, forKey: .deviceModel)
        try c.encode(diagnostic.sdkVersion, forKey: .sdkVersion)
        try c.encodeIfPresent(diagnostic.appBinary, forKey: .appBinary)
        try c.encode(diagnostic.periodFrom, forKey: .periodFrom)
        try c.encode(diagnostic.periodTo, forKey: .periodTo)
        try c.encodeIfPresent(diagnostic.durationMs, forKey: .durationMs)
        try c.encodeIfPresent(diagnostic.sampledMs, forKey: .sampledMs)
        try c.encodeIfPresent(diagnostic.sessionID, forKey: .sessionID)
        try c.encodeIfPresent(diagnostic.hangT, forKey: .hangT)
        try c.encode(diagnostic.stackTrim, forKey: .stackTrim)
        try c.encodeIfPresent(diagnostic.meta, forKey: .meta)
    }
}

public struct SessionDiagnosticDraft: Sendable, Equatable {
    public var type: SessionDiagnosticType
    public var kind: SessionDiagnostic.Kind {
        get { type.kind ?? .hang }
        set { type = SessionDiagnosticType(newValue) }
    }
    public var periodFrom: Int
    public var periodTo: Int
    public var durationMs: Int?
    public var sampledMs: Int?
    public var appVersion: String?
    public var build: String?
    public var osVersion: String?
    public var deviceModel: String?
    public var stack: Data
    public var meta: [String: SessionValue]?

    public init(kind: SessionDiagnostic.Kind, periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil,
                appVersion: String? = nil, build: String? = nil, osVersion: String? = nil, deviceModel: String? = nil,
                stack: Data, meta: [String: SessionValue]? = nil) {
        self.init(type: SessionDiagnosticType(kind), periodFrom: periodFrom, periodTo: periodTo, durationMs: durationMs, sampledMs: sampledMs,
                  appVersion: appVersion, build: build, osVersion: osVersion, deviceModel: deviceModel, stack: stack, meta: meta)
    }

    public init(type: SessionDiagnosticType, periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil,
                appVersion: String? = nil, build: String? = nil, osVersion: String? = nil, deviceModel: String? = nil,
                stack: Data, meta: [String: SessionValue]? = nil) {
        self.type = type
        self.periodFrom = periodFrom
        self.periodTo = periodTo
        self.durationMs = durationMs
        self.sampledMs = sampledMs
        self.appVersion = appVersion
        self.build = build
        self.osVersion = osVersion
        self.deviceModel = deviceModel
        self.stack = stack
        self.meta = meta
    }
}

public struct SessionRecentHang: Sendable, Equatable, Codable {
    public var sessionID: String
    public var at: Int
    public var t: Int
    public var ms: Int
    public var appVersion: String
    public var build: String

    public init(sessionID: String, at: Int, t: Int, ms: Int, appVersion: String, build: String) {
        self.sessionID = sessionID
        self.at = at
        self.t = t
        self.ms = ms
        self.appVersion = appVersion
        self.build = build
    }
}

extension SessionRules {
    public static let diagnosticSlackMs = 10 * 60 * 1000

    public static func matchHang(_ hangs: [SessionRecentHang], from: Int, to: Int, durationMs: Int?) -> SessionRecentHang? {
        let inPeriod = hangs.filter { $0.at >= from - diagnosticSlackMs && $0.at <= to + diagnosticSlackMs }
        guard let durationMs else { return inPeriod.max { $0.at < $1.at } }
        let tolerance = max(1500, durationMs / 2)
        return inPeriod
            .filter { abs($0.ms - durationMs) <= tolerance }
            .min { a, b in
                let da = abs(a.ms - durationMs), db = abs(b.ms - durationMs)
                return da == db ? a.at > b.at : da < db
            }
    }

    public static func trimStack(_ stack: Data, maxBytes: Int) -> (Data, SessionDiagnostic.StackTrim) {
        let tree = SessionJSONBytes(stack)
        guard let members = tree.document(), let threads = tree.member("callStacks", in: members).flatMap({ tree.array(at: $0.lowerBound) }) else {
            return (SessionDiagnostic.emptyStack, .dropped)
        }
        if stack.count <= maxBytes { return (stack, .none) }
        let attributed = threads.filter { thread in
            tree.object(at: thread.lowerBound).map { tree.isTrue(tree.member("threadAttributed", in: $0.members)) } ?? false
        }
        if !attributed.isEmpty {
            let kept = tree.joined(members, replacing: "callStacks", with: tree.list(attributed))
            if kept.count <= maxBytes { return (kept, .attributedThread) }
        }
        return (SessionDiagnostic.emptyStack, .dropped)
    }

    public static let crashMetaTextMax = 200

    public static func crashMeta(exceptionType: Int?, exceptionCode: Int?, signal: Int?, terminationReason: String?,
                                 exceptionName: String?, exceptionClassName: String?) -> [String: SessionValue] {
        var out: [String: SessionValue] = [:]
        if let exceptionType { out["exceptionType"] = .int(exceptionType) }
        if let exceptionCode { out["exceptionCode"] = .int(exceptionCode) }
        if let signal { out["signal"] = .int(signal) }
        let texts = ["terminationReason": terminationReason, "exceptionName": exceptionName, "exceptionClassName": exceptionClassName]
        for (key, value) in texts {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out[key] = .string(String(trimmed.prefix(crashMetaTextMax))) }
        }
        return out
    }

    public static func osVersionNumber(_ text: String) -> String {
        if let range = text.range(of: #"\d+(\.\d+)+"#, options: .regularExpression) { return String(text[range]) }
        let cut = String(text.prefix(64))
        return cut.isEmpty ? "unknown" : cut
    }
}

extension RandomSessionIDs {
    public static func makeDiagnosticID() -> String {
        var generator = SystemRandomNumberGenerator()
        return "dgn_" + String((0..<20).map { _ in alphabet.randomElement(using: &generator)! })
    }
}

public enum SessionDiagnosticReply: Sendable, Equatable {
    case stored
    case dropped
}

public protocol SessionDiagnosticSink: Sendable {
    func send(_ diagnostic: SessionDiagnostic) async throws -> SessionDiagnosticReply
}

public actor SessionDiagnosticOutbox {
    public let sink: any SessionDiagnosticSink
    public let directory: URL
    public let maxFiles: Int
    public let maxAgeMs: Int
    public let maxStackBytes: Int
    private let clock: any SessionClock
    private let files: SessionDiagnosticFiles
    private var recovered = false
    private var sending = false

    public init(sink: any SessionDiagnosticSink, directory: URL, maxFiles: Int = 20, maxAgeMs: Int = 7 * 24 * 3_600_000,
                maxStackBytes: Int = 200 * 1024, clock: any SessionClock = SystemSessionClock()) {
        self.sink = sink
        self.directory = directory.appending(path: "sessions/diagnostics", directoryHint: .isDirectory)
        self.maxFiles = maxFiles
        self.maxAgeMs = maxAgeMs
        self.maxStackBytes = maxStackBytes
        self.clock = clock
        files = SessionDiagnosticFiles(directory: self.directory, maxFiles: maxFiles)
    }

    public init(sink: any SessionDiagnosticSink) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.init(sink: sink, directory: base)
    }

    public func add(_ diagnostic: SessionDiagnostic) {
        recoverOnce()
        guard let body = try? fitted(diagnostic).jsonData() else { return }
        files.add(body, id: diagnostic.id, atMs: clock.nowMs())
    }

    public func waitingIDs() -> [String] {
        recoverOnce()
        return files.waiting().map(SessionDiagnosticFiles.id)
    }

    public func flush() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        recoverOnce()
        let now = clock.nowMs()
        for name in files.waiting() {
            guard now - SessionDiagnosticFiles.addedAt(name) <= maxAgeMs else {
                files.remove(name)
                continue
            }
            guard let diagnostic = files.read(name) else { continue }
            files.startSending(name)
            do {
                _ = try await sink.send(fitted(diagnostic))
            } catch {
                files.keepForLater(name)
                return
            }
            files.sent(name)
        }
    }

    private func fitted(_ diagnostic: SessionDiagnostic) -> SessionDiagnostic {
        let (stack, trim) = SessionRules.trimStack(diagnostic.stack, maxBytes: maxStackBytes)
        guard trim != .none else { return diagnostic }
        var fitted = diagnostic
        (fitted.stack, fitted.stackTrim) = (stack, trim)
        return fitted
    }

    private func recoverOnce() {
        guard !recovered else { return }
        recovered = true
        files.recover()
    }
}
