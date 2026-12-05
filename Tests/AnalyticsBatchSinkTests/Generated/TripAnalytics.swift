import AnalyticsCore

public enum TripEvent: AnalyticsEvent {

    case appOpened(firstLaunch: Bool, entry: Entry)

    case tripCreated(source: Source, nth: Int)

    case blockSeen(renderId: RenderId, blockKey: BlockKey, position: Int)

    case consultAnswerFinished(result: AnswerResult, secondsToFirstReply: Double)

    public enum Entry: String, Sendable, CaseIterable {
        case icon
        case notification
        case widget
        case link
    }

    public enum Source: String, Sendable, CaseIterable {
        case destination
        case paste
        case sampleCopy = "sample_copy"
    }

    public enum AnswerResult: String, Sendable, CaseIterable {
        case completed
        case failed
        case interrupted
    }

    public struct RenderId: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[A-Za-z0-9_-]{8,40}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public struct BlockKey: Sendable, Hashable, CustomStringConvertible {

        public let rawValue: String

        public init?(_ rawValue: String) {
            guard rawValue.count <= 64,
                  let pattern = try? Regex(#"[a-z]+:[A-Za-z0-9_-]{1,56}"#),
                  (try? pattern.wholeMatch(in: rawValue)) != nil
            else { return nil }
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public var name: String {
        switch self {
        case .appOpened(_, _): return "app_opened"
        case .tripCreated(_, _): return "trip_created"
        case .blockSeen(_, _, _): return "block_seen"
        case .consultAnswerFinished(_, _): return "consult_answer_finished"
        }
    }

    public var kind: EventKind {
        switch self {
        case .appOpened(_, _): return .screen
        case .tripCreated(_, _): return .outcome
        case .blockSeen(_, _, _): return .impression
        case .consultAnswerFinished(_, _): return .outcome
        }
    }

    public var dedup: DedupScope {
        switch self {
        case .appOpened(_, _): return .session
        case .tripCreated(_, _): return .always
        case .blockSeen(_, _, _): return .always
        case .consultAnswerFinished(_, _): return .always
        }
    }

    public var parameters: [String: AnalyticsValue] {
        switch self {
        case let .appOpened(firstLaunch, entry): return ["first_launch": .flag(firstLaunch), "entry": .text(entry.rawValue)]
        case let .tripCreated(source, nth): return ["source": .text(source.rawValue), "nth": .bucket(nth, edges: [1, 2, 3])]
        case let .blockSeen(renderId, blockKey, position): return ["render_id": .text(renderId.rawValue), "block_key": .text(blockKey.rawValue), "position": .bucket(position, edges: [1, 2, 3, 5, 10])]
        case let .consultAnswerFinished(result, secondsToFirstReply): return ["result": .text(result.rawValue), "seconds_to_first_reply": .number(secondsToFirstReply)]
        }
    }
}

public enum TripUserProperty: AnalyticsUserProperty {

    case plan(Plan)

    case trips(Int)

    public enum Plan: String, Sendable, CaseIterable {
        case free
        case trial
        case yearly
        case monthly
    }

    public var name: String {
        switch self {
        case .plan: return "plan"
        case .trips: return "trips"
        }
    }

    public var value: String {
        switch self {
        case let .plan(value): return value.rawValue
        case let .trips(value): return AnalyticsValue.bucket(value, edges: [1, 2, 5]).description
        }
    }
}

public extension AnalyticsClient {

    func track(_ event: TripEvent) {
        track(event as any AnalyticsEvent)
    }

    func setUserProperty(_ property: TripUserProperty) {
        setUserProperty(property as any AnalyticsUserProperty)
    }
}
