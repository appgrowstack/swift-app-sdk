import Observation
import ReviewCore
import StoreKit
import SwiftUI

@MainActor
@Observable
public final class ReviewRequestBridge {

    struct Pending {
        let id: UUID
        let continuation: CheckedContinuation<ReviewAskOutcome, Never>
    }

    public private(set) var pendingID: UUID?
    @ObservationIgnored private var pending: Pending?
    @ObservationIgnored private var hosts = 0

    public init() {}

    public var hasHost: Bool { hosts > 0 }

    @discardableResult
    public func requestSystemPrompt() async -> ReviewAskOutcome {
        guard hasHost else { return .abandoned(.noHost) }
        guard pending == nil else { return .abandoned(.alreadyPending) }
        return await withCheckedContinuation { continuation in
            let id = UUID()
            pending = Pending(id: id, continuation: continuation)
            pendingID = id
        }
    }

    func attachHost() {
        hosts += 1
    }

    func detachHost() {
        hosts = max(0, hosts - 1)
        if hosts == 0, let id = pendingID { resolve(id, with: .abandoned(.interrupted)) }
    }

    func isPending(_ id: UUID) -> Bool {
        pending?.id == id
    }

    func resolve(_ id: UUID, with outcome: ReviewAskOutcome) {
        guard let current = pending, current.id == id else { return }
        pending = nil
        pendingID = nil
        current.continuation.resume(returning: outcome)
    }
}

struct ReviewRequestHost: ViewModifier {

    let bridge: ReviewRequestBridge
    let suppressed: Bool
    let delay: Duration

    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { bridge.attachHost() }
            .onDisappear { bridge.detachHost() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active, let id = bridge.pendingID { bridge.resolve(id, with: .abandoned(.sceneInactive)) }
            }
            .onChange(of: suppressed) { _, isSuppressed in
                if isSuppressed, let id = bridge.pendingID { bridge.resolve(id, with: .abandoned(.obstructed)) }
            }
            .task(id: bridge.pendingID) {
                guard let id = bridge.pendingID else { return }
                guard scenePhase == .active else { return bridge.resolve(id, with: .abandoned(.sceneInactive)) }
                guard !suppressed else { return bridge.resolve(id, with: .abandoned(.obstructed)) }
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return bridge.resolve(id, with: .abandoned(.interrupted))
                }
                guard bridge.isPending(id) else { return }
                requestReview()
                bridge.resolve(id, with: .requested)
            }
    }
}

extension View {

    public func reviewRequests(
        _ bridge: ReviewRequestBridge,
        suppressed: Bool = false,
        delay: Duration = .milliseconds(1800)
    ) -> some View {
        modifier(ReviewRequestHost(bridge: bridge, suppressed: suppressed, delay: delay))
    }
}
