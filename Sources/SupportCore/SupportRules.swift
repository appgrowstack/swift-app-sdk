import Foundation

package enum SupportFailure: Sendable, Equatable {
    case rateLimited
    case failed
}

package enum SupportRules {
    package static func canSend(_ text: String, sending: Bool) -> Bool {
        !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package static func failure(for error: any Error) -> SupportFailure {
        if case SupportError.rateLimited = error { return .rateLimited }
        return .failed
    }
}
