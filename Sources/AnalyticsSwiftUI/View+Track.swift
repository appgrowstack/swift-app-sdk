import AnalyticsCore
import SwiftUI

public extension View {

    func trackScreen(
        _ event: any AnalyticsEvent,
        dwell: TimeInterval = 1.0
    ) -> some View {
        modifier(TrackScreenModifier(event: event, dwell: dwell))
    }

    @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func trackImpression(
        _ event: any AnalyticsEvent,
        threshold: Double = 0.5,
        dwell: TimeInterval = 1.0
    ) -> some View {
        modifier(TrackImpressionModifier(event: event, threshold: threshold, dwell: dwell))
    }
}

private struct TrackScreenModifier: ViewModifier {

    @Environment(\.analytics) private var analytics
    @Environment(\.scenePhase) private var scenePhase

    let event: any AnalyticsEvent
    let dwell: TimeInterval

    @State private var session: ImpressionSession?

    func body(content: Content) -> some View {
        content
            .onAppear {
                let session = session ?? makeSession()
                self.session = session
                session.appeared()
            }
            .onDisappear { session?.disappeared() }
            .onChange(of: scenePhase) { _, phase in
                session?.sceneChanged(isActive: phase == .active)
            }
    }

    private func makeSession() -> ImpressionSession {
        ImpressionSession(event: event, client: analytics, tracker: ImpressionTracker(dwell: dwell))
    }
}

@available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
private struct TrackImpressionModifier: ViewModifier {

    @Environment(\.analytics) private var analytics
    @Environment(\.scenePhase) private var scenePhase

    let event: any AnalyticsEvent
    let threshold: Double
    let dwell: TimeInterval

    @State private var session: ImpressionSession?

    func body(content: Content) -> some View {
        content
            .onScrollVisibilityChange(threshold: threshold) { visible in
                let session = session ?? makeSession()
                self.session = session
                session.visibilityChanged(isVisible: visible)
            }
            .onDisappear { session?.disappeared() }
            .onChange(of: scenePhase) { _, phase in
                session?.sceneChanged(isActive: phase == .active)
            }
    }

    private func makeSession() -> ImpressionSession {
        ImpressionSession(event: event, client: analytics, tracker: ImpressionTracker(dwell: dwell))
    }
}
