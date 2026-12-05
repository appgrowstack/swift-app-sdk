import AnalyticsCore
import Foundation

@MainActor
public final class ImpressionSession {

    private var tracker: ImpressionTracker
    private let event: any AnalyticsEvent
    private let client: any AnalyticsClient
    private let sleep: @Sendable (TimeInterval) async -> Void

    private var pending: Task<Void, Never>?

    public init(
        event: any AnalyticsEvent,
        client: any AnalyticsClient,
        tracker: ImpressionTracker = ImpressionTracker(),
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
            try? await Task.sleep(for: .seconds(seconds))
        }
    ) {
        self.event = event
        self.client = client
        self.tracker = tracker
        self.sleep = sleep
    }

    public func appeared() {
        advance(tracker.visible(true))
    }

    public func disappeared() {
        cancel()
        tracker.endEpisode()
    }

    public func visibilityChanged(isVisible: Bool) {
        advance(tracker.visible(isVisible))
    }

    public func sceneChanged(isActive: Bool) {
        advance(tracker.foreground(isActive))
    }

    public func settled() async {
        await pending?.value
    }

    public var hasFired: Bool { tracker.hasFired }

    private func advance(_ action: ImpressionTracker.Action) {
        switch action {
        case .none:
            break
        case .cancelDwell:
            cancel()
        case let .startDwell(seconds):
            cancel()
            pending = Task { [weak self, sleep] in
                await sleep(seconds)
                guard !Task.isCancelled, let self else { return }
                guard self.tracker.dwellCompleted() else { return }
                self.client.track(self.event)
            }
        }
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
    }
}
