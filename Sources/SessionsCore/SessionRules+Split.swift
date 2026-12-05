import Foundation

extension SessionRules {
    package static func split(_ steps: [(t: Int, k: LifecycleStep)]) -> Split {
        var sessions: [SplitSession] = []
        var sessionOf: [Int] = []
        var backgroundAt: Int?
        for step in steps {
            switch step.k {
            case .launch:
                if !sessions.isEmpty { sessions[sessions.count - 1].by = .launch }
                sessions.append(SplitSession(start: step.t))
                backgroundAt = nil
            case .background:
                if sessions.isEmpty { sessions.append(SplitSession(start: step.t)) }
                backgroundAt = step.t
            case .foreground:
                if sessions.isEmpty {
                    sessions.append(SplitSession(start: step.t))
                } else if let at = backgroundAt, step.t - at >= backgroundTimeoutMs {
                    sessions[sessions.count - 1].end = at
                    sessions[sessions.count - 1].by = .backgroundTimeout
                    sessions.append(SplitSession(start: step.t))
                }
                backgroundAt = nil
            }
            sessionOf.append(sessions.count - 1)
        }
        return Split(sessionOfStep: sessionOf, sessions: sessions)
    }
}
