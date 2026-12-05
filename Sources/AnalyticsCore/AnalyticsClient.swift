public protocol AnalyticsClient: Sendable {

    func track(_ event: any AnalyticsEvent)

    func setUserProperty(_ property: any AnalyticsUserProperty)
}

public struct NoopAnalytics: AnalyticsClient {

    public init() {}

    public func track(_ event: any AnalyticsEvent) {}

    public func setUserProperty(_ property: any AnalyticsUserProperty) {}
}

public struct MultiplexAnalytics: AnalyticsClient {

    private let clients: [any AnalyticsClient]

    public init(_ clients: [any AnalyticsClient]) {
        self.clients = clients
    }

    public func track(_ event: any AnalyticsEvent) {
        for client in clients { client.track(event) }
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {
        for client in clients { client.setUserProperty(property) }
    }
}
