import AnalyticsCore
import SwiftUI

private struct AnalyticsClientKey: EnvironmentKey {
    static let defaultValue: any AnalyticsClient = NoopAnalytics()
}

public extension EnvironmentValues {

    var analytics: any AnalyticsClient {
        get { self[AnalyticsClientKey.self] }
        set { self[AnalyticsClientKey.self] = newValue }
    }
}

public extension View {

    func analytics(_ client: any AnalyticsClient) -> some View {
        environment(\.analytics, client)
    }
}
