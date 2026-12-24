import AppEnvironment
import AppGrowStackCore
import AppLinks
import CampaignCore
import ConfigAppGrowStack
import ConfigCore
import ConfigTesting
import Foundation
import MediaAppGrowStack
import MediaCore
import RulesCore
import SessionsAppGrowStack
import SessionsCore
import SessionsTesting

struct FlowError: Error {
    let code: String
    let message: String
}

final class Env: @unchecked Sendable {
    let lock = NSLock()
    let clock = FakeSessionClock(1_795_230_000_000)
    var answers: [(status: Int, body: String, headers: [String: String])] = []
    var requests: [J] = []
    var records: [J] = []
    let stackStorage = MemoryAppGrowStackStorage()
    let configStorage = MemoryConfigStorage()
    let sessionStore = InMemorySessionStateStore()
    let mediaStorage = MemoryMediaCatalogStorage()
    let mediaDirectory = FileManager.default.temporaryDirectory.appending(path: "sdk-flow-media-\(UUID().uuidString)", directoryHint: .isDirectory)

    var now: Date { Date(timeIntervalSince1970: Double(clock.nowMs()) / 1000) }

    func record(_ name: String, _ params: J) {
        lock.withLock { records.append(.object(["name": .string(name), "params": params])) }
    }

    var state: J {
        lock.withLock {
            .object(["now_ms": .int(clock.nowMs()), "requests": .array(requests), "records": .array(records),
                     "answers_left": .int(answers.count)])
        }
    }

    func stack(firstSeenMs: Int?, reason: AppEnvironment.Reason = .simulator) -> AppGrowStack {
        AppGrowStack(
            publicKey: "pk_flow",
            signingKeys: [],
            server: .staging,
            installID: "flow-install",
            assignment: { nil },
            storefront: { nil },
            firstSeenAt: firstSeenMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
            app: AppGrowStackApp(platform: "ios", version: "2.0.0", build: "200", environment: AppEnvironment(reason: reason), lang: "ja", region: "JP"),
            storage: stackStorage,
            deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "flow-device"),
            http: FakeHTTP(env: self),
            meStore: MemoryAppGrowStackMeStore(),
            now: { [clock] in Date(timeIntervalSince1970: Double(clock.nowMs()) / 1000) }
        )
    }
}

struct FakeHTTP: AppGrowStackHTTP {
    let env: Env

    struct Offline: Error {}

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var entry: [String: J] = [
            "method": .string(request.httpMethod ?? "GET"),
            "path": .string(request.url?.path() ?? "")
        ]
        var headers: [String: J] = [:]
        for name in ["If-None-Match", "Content-Type"] {
            if let value = request.value(forHTTPHeaderField: name) { headers[name] = .string(value) }
        }
        entry["headers"] = .object(headers)
        if let body = request.httpBody { entry["body"] = .string(String(decoding: body, as: UTF8.self)) }
        let answer: (status: Int, body: String, headers: [String: String])? = env.lock.withLock {
            env.requests.append(.object(entry))
            return env.answers.isEmpty ? nil : env.answers.removeFirst()
        }
        guard let answer, answer.status != 0 else { throw Offline() }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        return (Data(answer.body.utf8), response)
    }
}

@MainActor
protocol Store: AnyObject {
    var name: String { get }
    var operations: [String] { get }
    var state: J { get }
    func run(_ op: String, _ args: J) async throws
}

@MainActor
final class EnvStore: Store {
    let env: Env
    init(env: Env) { self.env = env }
    let name = "env"
    let operations = ["answer", "clock", "advance", "clear"]
    var state: J { env.state }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "answer":
            let status = args["status"]?.int ?? 200
            let body = args["body"].map { $0.string ?? $0.text } ?? ""
            let headers = (args["headers"]?.object ?? [:]).compactMapValues(\.string)
            env.lock.withLock { env.answers.append((status, body, headers)) }
        case "clock":
            guard let ms = args["now_ms"]?.int else { throw FlowError(code: "bad_args", message: "now_ms") }
            env.clock.set(ms)
        case "advance":
            env.clock.advance(ms: args["ms"]?.int ?? 0)
        case "clear":
            env.lock.withLock { env.requests = []; env.records = [] }
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }
}

@MainActor
final class ConfigStore: Store {
    let env: Env
    var config: RemoteConfigValues?
    var lastRead: J = .null
    var lastRefresh: J = .null
    init(env: Env) { self.env = env }
    let name = "config"
    let operations = ["launch", "refresh", "read"]

    var state: J {
        var stored: J = .null
        if let data = env.configStorage.setData {
            stored = .object(["etag": env.configStorage.etag.map(J.string) ?? .null,
                              "version": J.parse(data)?["version"] ?? .null])
        }
        return .object(["stored": stored, "set_version": .int(config?.session.setVersion ?? 0),
                        "last_read": lastRead, "last_refresh": lastRefresh])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            let stack = env.stack(firstSeenMs: args["first_seen_ms"]?.int)
            let bundled = args["bundled"].flatMap { $0 == .null ? nil : BundledConfigSetSource(data: $0.data) }
            let fallback: (any ConfigSetSource)? = args["fallback"]?.bool == true ? bundled : nil
            let env = self.env
            config = RemoteConfigValues(
                source: stack.configSource(fallback: fallback),
                storage: env.configStorage,
                bundled: bundled,
                context: stack.configContext,
                assignment: ConfigAssignment(id: stack.installID, source: .installID),
                now: env.now,
                record: { event in env.record(event.name, .object(event.parameters.mapValues { J.parse($0.data()) ?? .null })) }
            )
            lastRead = .null
            lastRefresh = .null
        case "refresh":
            let config = try require()
            lastRefresh = .object(["saved": .bool(await config.refresh())])
        case "read":
            let config = try require()
            guard let key = args["key"]?.string, let type = args["type"]?.string.flatMap(ConfigFlagType.init(rawValue:)) else {
                throw FlowError(code: "bad_args", message: "key and type")
            }
            let fallback = JSONValue.parse(args["default"]?.data ?? Data("null".utf8)) ?? .null
            let read = config.read(key, as: type, default: fallback)
            lastRead = .object(["key": .string(key), "value": J.parse(read.value.data()) ?? .null,
                                "source": .string(read.source.rawValue), "variant": read.variant.map(J.string) ?? .null])
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func require() throws -> RemoteConfigValues {
        guard let config else { throw FlowError(code: "op_failed", message: "launch first") }
        return config
    }
}

@MainActor
final class BundledStore: Store {
    var lastEtag: J = .null
    let name = "bundled"
    let operations = ["etag"]
    var state: J { .object(["etag": lastEtag]) }

    func run(_ op: String, _ args: J) async throws {
        guard op == "etag" else { throw FlowError(code: "unknown_op", message: op) }
        let data = Data((args["text"]?.string ?? "").utf8)
        switch args["kind"]?.string {
        case "config": lastEtag = .string(BundledConfigSetSource(data: data).etag)
        case "campaign": lastEtag = BundledCampaignSetFetcher(data: data).etag.map(J.string) ?? .null
        default: throw FlowError(code: "bad_args", message: "kind")
        }
    }
}

@MainActor
final class SessionsStore: Store {
    let env: Env
    var sessions: AppSessions?
    init(env: Env) { self.env = env }
    let name = "sessions"
    let operations = ["launch", "screen", "observe", "background", "foreground", "flush"]
    var state: J {
        .object(["session_id": sessions?.currentSessionID.map(J.string) ?? .null,
                 "waiting_batches": .int(sessions?.waitingBatches ?? 0)])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            let stack = env.stack(firstSeenMs: nil)
            let device = args["device"] ?? .object([:])
            let info = SessionDeviceInfo(
                installID: nil, uid: device["uid"]?.string,
                platform: SessionPlatform(rawValue: device["platform"]?.string ?? "ios") ?? .ios,
                appVersion: device["app_version"]?.string ?? "2.0.0", build: device["build"]?.string ?? "200",
                environment: AppEnvironment(reason: AppEnvironment.Reason(rawValue: device["environment_reason"]?.string ?? "simulator") ?? .simulator), lang: device["lang"]?.string ?? "ja",
                region: device["region"]?.string ?? "JP", timeZone: device["time_zone"]?.string ?? "UTC",
                osVersion: device["os_version"]?.string ?? "1.0", deviceModel: device["device_model"]?.string ?? "flow",
                screen: SessionDevice.Screen(w: Double(device["screen"]?["w"]?.int ?? 390), h: Double(device["screen"]?["h"]?.int ?? 844),
                                             scale: Double(device["screen"]?["scale"]?.int ?? 3))
            )
            let recorder = AppSessions(sink: stack.sessionSink(), deviceInfo: { info }, store: env.sessionStore,
                                       clock: env.clock, ids: SequenceSessionIDs())
            sessions = recorder
            recorder.start()
        case "screen":
            try require().screen(args["name"]?.string ?? "")
        case "observe":
            var props: [String: SessionValue?] = [:]
            for (key, value) in args["props"]?.object ?? [:] {
                switch value {
                case .string(let s): props[key] = .string(s)
                case .int(let i): props[key] = .int(i)
                case .double(let d): props[key] = .double(d)
                case .bool(let b): props[key] = .bool(b)
                default: props[key] = .some(nil)
                }
            }
            try require().observe(args["name"]?.string ?? "", props)
        case "background":
            try require().enterBackground()
        case "foreground":
            try require().enterForeground()
        case "flush":
            try await require().flush()
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func require() throws -> AppSessions {
        guard let sessions else { throw FlowError(code: "op_failed", message: "launch first") }
        return sessions
    }
}

@MainActor
final class MediaStore: Store {
    let env: Env
    var media: MediaLibrary?
    var lastPick: J = .null
    var lastFile: J = .null
    var lastRefresh: J = .null
    init(env: Env) { self.env = env }
    let name = "media"
    let operations = ["launch", "refresh", "pick", "file"]

    var state: J {
        var stored: J = .null
        if let saved = env.mediaStorage.load() {
            stored = .object(["etag": saved.etag.map(J.string) ?? .null, "version": J.parse(saved.data)?["version"] ?? .null])
        }
        return .object(["stored": stored, "country": env.mediaStorage.country.map(J.string) ?? .null,
                        "catalog_version": .int(media?.catalogVersion ?? 0), "last_refresh": lastRefresh,
                        "last_pick": lastPick, "last_file": lastFile])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            let env = self.env
            media = env.stack(firstSeenMs: nil).startMedia(
                storage: env.mediaStorage, files: MediaFileStore(directory: env.mediaDirectory), now: { env.now },
                record: { failure in
                    env.record(failure.name, .object(["key": .string(failure.key), "reason": .string(failure.reason.rawValue),
                                                      "catalog_version": .int(failure.catalogVersion)]))
                })
            lastPick = .null
            lastFile = .null
            lastRefresh = .null
        case "refresh":
            lastRefresh = .object(["saved": .bool(try await require().refresh())])
        case "pick":
            let (key, appearance, width, scale) = try read(args)
            switch try require().pick(key, appearance: appearance, displayWidth: width, scale: scale) {
            case .success(let pick): lastPick = .object(["variant": .int(pick.variant), "sha256": .string(pick.file.sha256)])
            case .failure(let reason): lastPick = .object(["reason": .string(reason.rawValue)])
            }
        case "file":
            let (key, appearance, width, scale) = try read(args)
            switch try await require().file(key, appearance: appearance, displayWidth: width, scale: scale) {
            case .file(let url): lastFile = .object(["name": .string(url.lastPathComponent)])
            case .fallback(let reason): lastFile = .object(["reason": .string(reason.rawValue)])
            }
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func read(_ args: J) throws -> (String, MediaAppearance?, Double?, Double?) {
        guard let key = args["key"]?.string else { throw FlowError(code: "bad_args", message: "key") }
        let appearance = args["appearance"]?.string.flatMap(MediaAppearance.init(rawValue:))
        let width = args["display_width"]?.int.map(Double.init)
        let scale = args["scale"]?.int.map(Double.init)
        return (key, appearance, width, scale)
    }

    private func require() throws -> MediaLibrary {
        guard let media else { throw FlowError(code: "op_failed", message: "launch first") }
        return media
    }
}

@MainActor
final class LinksStore: Store {
    let env: Env
    let storage = MemoryAppLinksStorage()
    var links: AppLinks?
    var opened: [J] = []
    var starts = 0
    init(env: Env) { self.env = env }
    let name = "links"
    let operations = ["launch", "handle", "ready", "deliver"]

    var state: J {
        let facts = (links?.facts ?? [:]).mapValues { value -> J in
            switch value {
            case .string(let text): .string(text)
            case .int(let count): .int(count)
            }
        }
        return .object(["opened": .array(opened), "starts": .int(starts),
                        "pending": links?.pendingDestination.map(Self.json) ?? .null, "facts": .object(facts)])
    }

    static func json(_ destination: AppRouteDestination) -> J {
        .object(["route": .string(destination.route), "params": .object(destination.params.mapValues(J.string))])
    }

    func run(_ op: String, _ args: J) async throws {
        switch op {
        case "launch":
            guard let domain = args["web_domain"]?.string, let file = args["routes"] else { throw FlowError(code: "bad_args", message: "web_domain and routes") }
            let routes = AppRoutes(webDomain: domain, file: try AppRoutesFile(data: file.data))
            let env = self.env
            opened = []
            starts = 0
            let links = AppLinks(routes: routes, storage: storage, clipboard: NoClipboard(),
                                 openStart: { [weak self] in self?.starts += 1 },
                                 record: { event in
                                     env.record(event.name, .object(event.parameters.mapValues { value in
                                         switch value {
                                         case .string(let text): .string(text)
                                         case .bool(let flag): .bool(flag)
                                         }
                                     }))
                                 },
                                 now: { env.now })
            self.links = links
            for route in args["register"]?.array ?? routes.routes.map({ .string($0.id) }) {
                guard let id = route.string else { continue }
                links.register(route: id) { [weak self] in self?.opened.append(Self.json($0)) }
            }
        case "handle":
            guard let text = args["url"]?.string, let url = URL(string: text) else { throw FlowError(code: "bad_args", message: "url") }
            _ = try require().handle(url: url)
        case "ready":
            guard let need = args["need"]?.string.flatMap(AppRouteNeed.init(rawValue:)) else { throw FlowError(code: "bad_args", message: "need") }
            try require().markReady(need)
        case "deliver":
            let answer = try JSONDecoder().decode(Attribution.self, from: (args["answer"] ?? .null).data)
            try require().deliver(answer)
        default:
            throw FlowError(code: "unknown_op", message: op)
        }
    }

    private func require() throws -> AppLinks {
        guard let links else { throw FlowError(code: "op_failed", message: "launch first") }
        return links
    }
}

struct NoClipboard: LinkClipboard {
    func hasWebURL() async -> Bool { false }
}

@MainActor
func serve() async {
    let env = Env()
    let stores: [any Store] = [EnvStore(env: env), ConfigStore(env: env), BundledStore(), SessionsStore(env: env), MediaStore(env: env),
                               LinksStore(env: env), PurchasesStore(env: env), DebugStore(env: env), PaywallStore(env: env)]
    func write(_ value: J) {
        FileHandle.standardOutput.write(Data((value.text + "\n").utf8))
    }
    func store(_ request: J) throws -> any Store {
        guard let name = request["store"]?.string, let store = stores.first(where: { $0.name == name }) else {
            throw FlowError(code: "unknown_store", message: request["store"]?.string ?? "")
        }
        return store
    }
    write(.object(["ready": .bool(true), "protocol": .int(1)]))
    let lines = AsyncStream<String> { continuation in
        Thread.detachNewThread {
            while let line = readLine() { continuation.yield(line) }
            continuation.finish()
        }
    }
    for await line in lines {
        guard let request = J.parse(Data(line.utf8)), let id = request["id"] else {
            write(.object(["id": .null, "ok": .bool(false), "error": .object(["code": .string("bad_request"), "message": .string(line)])]))
            continue
        }
        do {
            let result: J
            switch request["cmd"]?.string {
            case "ls":
                result = .object(["protocol": .int(1), "stores": .array(stores.map { store in
                    .object(["name": .string(store.name), "state": store.state,
                             "operations": .array(store.operations.map { .object(["name": .string($0), "input": .object([:])]) })])
                })])
            case "get":
                let store = try store(request)
                result = .object(["name": .string(store.name), "state": store.state])
            case "do":
                let store = try store(request)
                guard let op = request["op"]?.string else { throw FlowError(code: "bad_request", message: "op") }
                guard store.operations.contains(op) else { throw FlowError(code: "unknown_op", message: op) }
                try await store.run(op, request["args"] ?? .object([:]))
                for _ in 0..<20 { await Task.yield() }
                result = .object(["name": .string(store.name), "state": store.state])
            case "quit":
                write(.object(["id": id, "ok": .bool(true), "result": .object([:])]))
                return
            default:
                throw FlowError(code: "bad_request", message: request["cmd"]?.string ?? "")
            }
            write(.object(["id": id, "ok": .bool(true), "result": result]))
        } catch let error as FlowError {
            write(.object(["id": id, "ok": .bool(false), "error": .object(["code": .string(error.code), "message": .string(error.message)])]))
        } catch {
            write(.object(["id": id, "ok": .bool(false), "error": .object(["code": .string("op_failed"), "message": .string("\(error)")])]))
        }
    }
}

await serve()
