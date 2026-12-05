import Foundation

public protocol AnalyticsEvent: Sendable {

    var name: String { get }

    var parameters: [String: AnalyticsValue] { get }

    var kind: EventKind { get }

    var dedup: DedupScope { get }

    var dedupKey: String { get }

    var occurredAt: Date? { get }
}

public extension AnalyticsEvent {

    var dedupKey: String { name }

    var occurredAt: Date? { nil }

    func occurred(at date: Date) -> DatedEvent {
        DatedEvent(self, occurredAt: date)
    }

    var debugLine: String {
        guard !parameters.isEmpty else { return name }
        let rendered = parameters
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.description)" }
            .joined(separator: " ")
        return "\(name) \(rendered)"
    }
}

public struct DatedEvent: AnalyticsEvent {

    public let event: any AnalyticsEvent
    private let date: Date

    public init(_ event: any AnalyticsEvent, occurredAt: Date) {
        self.event = (event as? DatedEvent)?.event ?? event
        self.date = occurredAt
    }

    public var name: String { event.name }
    public var parameters: [String: AnalyticsValue] { event.parameters }
    public var kind: EventKind { event.kind }
    public var dedup: DedupScope { event.dedup }
    public var dedupKey: String { event.dedupKey }
    public var occurredAt: Date? { date }
}

public protocol AnalyticsUserProperty: Sendable {
    var name: String { get }
    var value: String { get }
}
