import AnalyticsCore
import Foundation
import os

public final class RecordingAnalytics: AnalyticsClient, Sendable {

    private let records = OSAllocatedUnfairLock(initialState: Records())

    private struct Records: Sendable {
        var events: [any AnalyticsEvent] = []
        var properties: [any AnalyticsUserProperty] = []
    }

    public init() {}

    public var events: [any AnalyticsEvent] {
        records.withLock { $0.events }
    }

    public var names: [String] {
        events.map(\.name)
    }

    public var lines: [String] {
        events.map(\.debugLine)
    }

    public var properties: [any AnalyticsUserProperty] {
        records.withLock { $0.properties }
    }

    public var propertyLines: [String] {
        properties.map { "\($0.name)=\($0.value)" }
    }

    public func count(of name: String) -> Int {
        names.filter { $0 == name }.count
    }

    public func track(_ event: any AnalyticsEvent) {
        records.withLock { $0.events.append(event) }
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {
        records.withLock { $0.properties.append(property) }
    }

    public func reset() {
        records.withLock { $0 = Records() }
    }
}
