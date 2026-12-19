import AnalyticsCore
import Foundation
import os

enum WireValue: Codable, Sendable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([WireValue])
    case object([String: WireValue])

    init(_ value: AnalyticsValue) {
        switch value {
        case let .text(text): self = .string(text)
        case let .count(count): self = .int(count)
        case let .number(number): self = .double(number)
        case let .flag(flag): self = .bool(flag)
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let flag = try? container.decode(Bool.self) { self = .bool(flag); return }
        if let count = try? container.decode(Int.self) { self = .int(count); return }
        if let number = try? container.decode(Double.self) { self = .double(number); return }
        if let text = try? container.decode(String.self) { self = .string(text); return }
        if let list = try? container.decode([WireValue].self) { self = .array(list); return }
        self = .object(try container.decode([String: WireValue].self))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(text): try container.encode(text)
        case let .int(count): try container.encode(count)
        case let .double(number): try container.encode(number)
        case let .bool(flag): try container.encode(flag)
        case .null: try container.encodeNil()
        case let .array(list): try container.encode(list)
        case let .object(object): try container.encode(object)
        }
    }
}

struct SpooledEvent: Codable, Sendable, Equatable {
    let id: String
    let name: String
    let occurredAt: Int
    let props: [String: WireValue]
    let appVersion: String
    let build: String
    let uid: String?
    var debug: EnvelopeDebug? = nil

    struct Origin: Equatable {
        let appVersion: String
        let build: String
        let uid: String?
        let debug: EnvelopeDebug?
    }

    var origin: Origin { Origin(appVersion: appVersion, build: build, uid: uid, debug: debug) }
}

struct SpoolState: Sendable {
    var events: [SpooledEvent] = []
    var generation = 0
    var isFlushing = false
    var isAutoFlushPending = false
    var notBefore: Date?
    var receiverNotBefore: Date?

    mutating func trim(to capacity: Int) {
        guard events.count > capacity else { return }
        events.removeFirst(events.count - capacity)
    }
}

actor SpoolFile {

    private struct Contents: Codable {
        static let currentFormat = 2
        var format = Contents.currentFormat
        var events: [SpooledEvent]
    }

    let url: URL
    private var writtenGeneration: Int?

    init(directory: URL) {
        url = directory.appending(path: "events.json")
    }

    nonisolated func load() -> [SpooledEvent] {
        guard let data = try? Data(contentsOf: url),
              let contents = try? JSONDecoder().decode(Contents.self, from: data),
              contents.format == Contents.currentFormat
        else { return [] }
        return contents.events
    }

    func persist(from state: OSAllocatedUnfairLock<SpoolState>) {
        let snapshot = state.withLock { $0 }
        guard snapshot.generation != writtenGeneration else { return }
        do {
            if snapshot.events.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            } else {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                let contents = Contents(events: snapshot.events)
                try JSONEncoder().encode(contents).write(to: url, options: .atomic)
            }
            writtenGeneration = snapshot.generation
        } catch {
        }
    }
}

struct BatchLayout {

    static let schemaVersion = 1

    let policy: BatchPolicy

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    struct Batch {
        var body: Data
        var included: [String]
        var oversized: [String]
    }

    func header(app: String, context: EnvelopeContext, origin: SpooledEvent.Origin, sentAt: Date) -> [String: WireValue] {
        var top: [String: WireValue] = [
            "schema_version": .int(Self.schemaVersion),
            "app": .string(app),
            "install_id": .string(context.installID),
            "app_version": .string(origin.appVersion),
            "build": .string(origin.build),
            "channel": .string(context.environment.channel),
            "environment": .string(context.environment.value.rawValue),
            "environment_reason": .string(context.environment.reason.rawValue),
            "lang": .string(context.lang),
            "region": .string(context.region),
            "sent_at": .int(Self.milliseconds(sentAt)),
        ]
        if let uid = origin.uid { top["uid"] = .string(uid) }
        if let debug = origin.debug { top["context"] = .object(["debug": debug.wire]) }
        return top
    }

    private struct Record: Encodable {
        let id: String
        let name: String
        let occurred_at: Int
        let props: [String: WireValue]
    }

    func batch(of candidates: [SpooledEvent], header: [String: WireValue]) throws -> Batch {
        let headerData = try Self.encoder.encode(header)
        var opening = Data(headerData.dropLast())
        opening.append(contentsOf: Array(#","events":["#.utf8))
        let closing = Data("]}".utf8)

        var size = opening.count + closing.count
        var pieces: [Data] = []
        var included: [String] = []
        var oversized: [String] = []

        for event in candidates.prefix(policy.maxEvents) {
            let piece = try Self.encoder.encode(
                Record(id: event.id, name: event.name, occurred_at: event.occurredAt, props: event.props)
            )
            let separator = pieces.isEmpty ? 0 : 1
            if size + separator + piece.count > policy.maxBytes {
                if pieces.isEmpty, opening.count + closing.count + piece.count > policy.maxBytes {
                    oversized.append(event.id)
                    continue
                }
                break
            }
            size += separator + piece.count
            pieces.append(piece)
            included.append(event.id)
        }

        var body = opening
        for (index, piece) in pieces.enumerated() {
            if index > 0 { body.append(UInt8(ascii: ",")) }
            body.append(piece)
        }
        body.append(closing)
        return Batch(body: body, included: included, oversized: oversized)
    }

    static func milliseconds(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000).rounded())
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
