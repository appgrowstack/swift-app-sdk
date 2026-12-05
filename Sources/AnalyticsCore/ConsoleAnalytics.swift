import Foundation
import os

public struct ConsoleAnalytics: AnalyticsClient {

    private let logger: Logger

    public init(
        subsystem: String = "dev.no-problem.swift-analytics",
        category: String = "analytics"
    ) {
        self.logger = Logger(subsystem: subsystem, category: category)
    }

    public func track(_ event: any AnalyticsEvent) {
        logger.info("event \(event.debugLine, privacy: .public)")
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {
        logger.info("property \(property.name, privacy: .public)=\(property.value, privacy: .public)")
    }
}
