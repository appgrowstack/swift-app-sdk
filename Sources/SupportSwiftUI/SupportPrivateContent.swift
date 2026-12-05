import SwiftUI

public enum SupportPrivatePart: String, Sendable, CaseIterable {
    case subject
    case body
    case email
    case ticketTitle = "ticket_title"
    case message
    case reply
}

extension EnvironmentValues {
    @Entry var supportPrivateContent: (@MainActor @Sendable (SupportPrivatePart, AnyView) -> AnyView)? = nil
}

extension View {
    public func supportPrivateContent(_ mark: @escaping @MainActor @Sendable (_ part: SupportPrivatePart, _ content: AnyView) -> AnyView) -> some View {
        environment(\.supportPrivateContent, mark)
    }

    func supportPrivate(_ part: SupportPrivatePart) -> some View {
        modifier(SupportPrivateModifier(part: part))
    }
}

struct SupportPrivateModifier: ViewModifier {
    let part: SupportPrivatePart
    @Environment(\.supportPrivateContent) private var mark

    func body(content: Content) -> some View {
        if let mark {
            mark(part, AnyView(content))
        } else {
            content
        }
    }
}
