import ActionCore
import AnalyticsCore
import AppLaunchCore

public struct ActionResultEvent: AnalyticsEvent {
    public let record: ActionRecord

    public init(_ record: ActionRecord) {
        self.record = record
    }

    public var name: String { ActionRecord.eventName }

    public var parameters: [String: AnalyticsValue] {
        record.parameters.mapValues { value in
            switch value {
            case .text(let text): .text(text)
            case .count(let count): .count(count)
            }
        }
    }

    public var kind: EventKind { .outcome }

    public var dedup: DedupScope { .always }
}

public struct StartupStageEvent: AnalyticsEvent {
    public let record: StartupStageRecord

    public init(_ record: StartupStageRecord) {
        self.record = record
    }

    public var name: String { StartupStageRecord.eventName }

    public var parameters: [String: AnalyticsValue] {
        ["stage": .text(record.stage), "result": .text(record.result.rawValue), "ms": .count(record.ms)]
    }

    public var kind: EventKind { .outcome }

    public var dedup: DedupScope { .always }
}

extension ActionReporter {
    public static func analytics(_ client: any AnalyticsClient) -> ActionReporter {
        ActionReporter { record in client.track(ActionResultEvent(record)) }
    }
}

extension Startup {
    public convenience init(_ steps: [StartupStep], analytics client: any AnalyticsClient) {
        self.init(steps) { record in client.track(StartupStageEvent(record)) }
    }
}
