import ActionCore
import SwiftUI

public struct ActionButtonState: Hashable, Sendable {
    public let readiness: ActionReadiness
    public let isRunning: Bool
    public let lastResult: ActionResult?

    public init(readiness: ActionReadiness, isRunning: Bool, lastResult: ActionResult?) {
        self.readiness = readiness
        self.isRunning = isRunning
        self.lastResult = lastResult
    }

    @MainActor
    public init(_ action: AppAction) {
        let readiness = action.readiness
        let isSolved = action.stoppedByReadiness && readiness.isReady
        self.init(readiness: readiness, isRunning: action.isRunning, lastResult: isSolved ? nil : action.lastResult)
    }

    public var isBlocked: Bool { !readiness.isReady }

    public var shownReason: ActionReason? {
        if isRunning { return nil }
        if let reason = readiness.reason { return reason }
        switch lastResult {
        case .blocked(let reason)?, .failed(let reason)?: return reason
        case .done?, nil: return nil
        }
    }
}

public struct ActionButton<Label: View>: View {
    private let action: AppAction
    private let message: (ActionReason) -> String
    private let alignment: HorizontalAlignment
    private let label: (ActionButtonState) -> Label
    @Environment(\.actionReasonFont) private var reasonFont
    @Environment(\.actionReasonColor) private var reasonColor

    public init(_ action: AppAction, alignment: HorizontalAlignment = .center, message: @escaping (ActionReason) -> String,
                @ViewBuilder label: @escaping (ActionButtonState) -> Label) {
        self.action = action
        self.alignment = alignment
        self.message = message
        self.label = label
    }

    public var body: some View {
        let state = ActionButtonState(action)
        VStack(alignment: alignment, spacing: 6) {
            Button {
                Task { await action.run() }
            } label: {
                label(state)
            }
            .disabled(state.isRunning)
            .accessibilityIdentifier("action.\(action.id.rawValue)")
            if let reason = state.shownReason {
                Text(message(reason))
                    .font(reasonFont)
                    .foregroundStyle(reasonColor)
                    .multilineTextAlignment(alignment == .leading ? .leading : alignment == .trailing ? .trailing : .center)
                    .accessibilityIdentifier("action.\(action.id.rawValue).reason")
            }
        }
    }
}

private struct ActionReasonFontKey: EnvironmentKey {
    static let defaultValue: Font = .footnote
}

private struct ActionReasonColorKey: EnvironmentKey {
    static let defaultValue: Color = .secondary
}

extension EnvironmentValues {
    public var actionReasonFont: Font {
        get { self[ActionReasonFontKey.self] }
        set { self[ActionReasonFontKey.self] = newValue }
    }

    public var actionReasonColor: Color {
        get { self[ActionReasonColorKey.self] }
        set { self[ActionReasonColorKey.self] = newValue }
    }
}

extension View {
    public func actionReasonStyle(font: Font = .footnote, color: Color = .secondary) -> some View {
        environment(\.actionReasonFont, font).environment(\.actionReasonColor, color)
    }
}
