import Foundation
import RulesCore

enum CampaignLaunch {
    struct Start {
        var state: CampaignStoredState
        var updatedFrom: String?
    }

    static func start(stored: CampaignStoredState?, context: CampaignContext, now: Date) -> Start {
        var state = stored ?? CampaignStoredState(firstSeenAt: now)
        if let given = context.firstSeenAt, given < state.firstSeenAt { state.firstSeenAt = given }
        let current = context.appVersion
        var updatedFrom: String?
        if let last = state.lastAppVersion, let from = AppVersion(last), let to = AppVersion(current), to > from {
            updatedFrom = last
        }
        state.lastAppVersion = current
        return Start(state: state, updatedFrom: updatedFrom)
    }
}
