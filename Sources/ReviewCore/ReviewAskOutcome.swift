public enum ReviewAskOutcome: Hashable, Sendable {

    case requested

    case abandoned(ReviewAbandonment)
}

public enum ReviewAbandonment: String, Hashable, Sendable, CaseIterable {
    case noHost = "no_host"
    case alreadyPending = "already_pending"
    case sceneInactive = "scene_inactive"
    case obstructed
    case interrupted
}
