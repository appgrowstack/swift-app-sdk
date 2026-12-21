import Foundation

public indirect enum SessionJSON: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([SessionJSON])
    case object([String: SessionJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([SessionJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: SessionJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(key: String) -> SessionJSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var byteCount: Int { (try? SessionDeepStack.run { [self] in try JSONEncoder().encode(self).count }) ?? 0 }

    public static func decoded(from data: Data) throws -> SessionJSON {
        try SessionDeepStack.run { try JSONDecoder().decode(SessionJSON.self, from: data) }
    }
}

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

public struct SessionDiagnostic: Sendable, Equatable, Codable {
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
    public var stack: SessionJSON
    public var meta: [String: SessionJSON]?

    public init(id: String, kind: Kind, installID: String, platform: SessionPlatform = .ios, appVersion: String, build: String,
                osVersion: String, deviceModel: String, sdkVersion: String = SessionsSDK.version, appBinary: String? = nil,
                periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil, sessionID: String? = nil,
                hangT: Int? = nil, stackTrim: StackTrim = .none, stack: SessionJSON, meta: [String: SessionJSON]? = nil) {
        self.init(id: id, type: SessionDiagnosticType(kind), installID: installID, platform: platform, appVersion: appVersion, build: build,
                  osVersion: osVersion, deviceModel: deviceModel, sdkVersion: sdkVersion, appBinary: appBinary,
                  periodFrom: periodFrom, periodTo: periodTo, durationMs: durationMs, sampledMs: sampledMs, sessionID: sessionID,
                  hangT: hangT, stackTrim: stackTrim, stack: stack, meta: meta)
    }

    public init(id: String, type: SessionDiagnosticType, installID: String, platform: SessionPlatform = .ios, appVersion: String, build: String,
                osVersion: String, deviceModel: String, sdkVersion: String = SessionsSDK.version, appBinary: String? = nil,
                periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil, sessionID: String? = nil,
                hangT: Int? = nil, stackTrim: StackTrim = .none, stack: SessionJSON, meta: [String: SessionJSON]? = nil) {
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

    enum CodingKeys: String, CodingKey {
        case id, platform, build, stack, meta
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

    public func jsonData() throws -> Data {
        try SessionDeepStack.run { [self] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(self)
        }
    }

    public static func decoded(from data: Data) throws -> SessionDiagnostic {
        try SessionDeepStack.run { try JSONDecoder().decode(SessionDiagnostic.self, from: data) }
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
    public var stack: SessionJSON
    public var meta: [String: SessionJSON]?

    public init(kind: SessionDiagnostic.Kind, periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil,
                appVersion: String? = nil, build: String? = nil, osVersion: String? = nil, deviceModel: String? = nil,
                stack: SessionJSON, meta: [String: SessionJSON]? = nil) {
        self.init(type: SessionDiagnosticType(kind), periodFrom: periodFrom, periodTo: periodTo, durationMs: durationMs, sampledMs: sampledMs,
                  appVersion: appVersion, build: build, osVersion: osVersion, deviceModel: deviceModel, stack: stack, meta: meta)
    }

    public init(type: SessionDiagnosticType, periodFrom: Int, periodTo: Int, durationMs: Int? = nil, sampledMs: Int? = nil,
                appVersion: String? = nil, build: String? = nil, osVersion: String? = nil, deviceModel: String? = nil,
                stack: SessionJSON, meta: [String: SessionJSON]? = nil) {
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

    public static func trimStack(_ stack: SessionJSON, maxBytes: Int) -> (SessionJSON, SessionDiagnostic.StackTrim) {
        if stack.byteCount <= maxBytes { return (stack, .none) }
        guard case .object(var tree) = stack else { return (.object(["callStacks": .array([])]), .dropped) }
        if case .array(let stacks)? = tree["callStacks"] {
            tree["callStacks"] = .array(stacks.filter { $0["threadAttributed"] == .bool(true) })
            let attributed = SessionJSON.object(tree)
            if attributed.byteCount <= maxBytes { return (attributed, .attributedThread) }
        }
        tree["callStacks"] = .array([])
        return (.object(tree), .dropped)
    }

    public static let crashMetaTextMax = 200

    public static func crashMeta(exceptionType: Int?, exceptionCode: Int?, signal: Int?, terminationReason: String?,
                                 exceptionName: String?, exceptionClassName: String?) -> [String: SessionJSON] {
        var out: [String: SessionJSON] = [:]
        if let exceptionType { out["exceptionType"] = .int(Int64(exceptionType)) }
        if let exceptionCode { out["exceptionCode"] = .int(Int64(exceptionCode)) }
        if let signal { out["signal"] = .int(Int64(signal)) }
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
    private var sending = false

    public init(sink: any SessionDiagnosticSink, directory: URL, maxFiles: Int = 20, maxAgeMs: Int = 7 * 24 * 3_600_000,
                maxStackBytes: Int = 200 * 1024, clock: any SessionClock = SystemSessionClock()) {
        self.sink = sink
        self.directory = directory.appending(path: "sessions/diagnostics", directoryHint: .isDirectory)
        self.maxFiles = maxFiles
        self.maxAgeMs = maxAgeMs
        self.maxStackBytes = maxStackBytes
        self.clock = clock
    }

    public init(sink: any SessionDiagnosticSink) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.init(sink: sink, directory: base)
    }

    public func add(_ diagnostic: SessionDiagnostic) {
        var kept = diagnostic
        (kept.stack, kept.stackTrim) = SessionRules.trimStack(diagnostic.stack, maxBytes: maxStackBytes)
        guard let data = try? kept.jsonData() else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appending(path: "\(clock.nowMs())-\(kept.id).json"), options: .atomic)
        let files = self.files()
        for old in files.prefix(max(0, files.count - maxFiles)) { try? FileManager.default.removeItem(at: old) }
    }

    public func pending() -> [SessionDiagnostic] {
        files().compactMap { file in (try? Data(contentsOf: file)).flatMap { try? SessionDiagnostic.decoded(from: $0) } }
    }

    public func flush() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        let now = clock.nowMs()
        for file in files() {
            let added = Int(file.lastPathComponent.split(separator: "-").first ?? "") ?? 0
            guard now - added <= maxAgeMs,
                  let data = try? Data(contentsOf: file),
                  let diagnostic = try? SessionDiagnostic.decoded(from: data) else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            do {
                _ = try await sink.send(diagnostic)
            } catch {
                return
            }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func files() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }
            .sorted { (Int($0.split(separator: "-").first ?? "") ?? 0, $0) < (Int($1.split(separator: "-").first ?? "") ?? 0, $1) }
            .map { directory.appending(path: $0) }
    }
}
