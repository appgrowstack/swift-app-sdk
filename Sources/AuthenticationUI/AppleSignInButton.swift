import SwiftUI
import AuthenticationServices
import Authentication

public struct AppleSignInButton: View {
    @Environment(\.authenticationStore) private var store
    @State private var isLoading = false

    private let style: ASAuthorizationAppleIDButton.Style
    private let type: ASAuthorizationAppleIDButton.ButtonType
    private let action: (@MainActor () async -> Void)?
    private let onError: (@MainActor (any Error) -> Void)?

    public init(
        style: ASAuthorizationAppleIDButton.Style = .black,
        type: ASAuthorizationAppleIDButton.ButtonType = .signIn,
        onError: (@MainActor (any Error) -> Void)? = nil
    ) {
        self.style = style
        self.type = type
        self.action = nil
        self.onError = onError
    }

    public init(
        style: ASAuthorizationAppleIDButton.Style = .black,
        type: ASAuthorizationAppleIDButton.ButtonType = .signIn,
        perform action: @escaping @MainActor () async -> Void
    ) {
        self.style = style
        self.type = type
        self.action = action
        self.onError = nil
    }

    public var body: some View {
        AppleIDButtonRepresentable(style: style, type: type) {
            run()
        }
        .frame(height: 56)
        .disabled(isDisabled)
        .overlay {
            if isLoading {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.black.opacity(0.3))
                    .overlay { ProgressView().tint(.white) }
            }
        }
    }

    private var isDisabled: Bool {
        isLoading || (action == nil && store == nil)
    }

    private func run() {
        isLoading = true
        Task {
            defer { isLoading = false }
            if let action {
                await action()
            } else {
                await signInWithStore()
            }
        }
    }

    private func signInWithStore() async {
        guard let store else { return }
        do {
            try await store.signIn(using: .apple)
        } catch let error as AuthError where error.code == .cancelled {
        } catch {
            onError?(error)
        }
    }
}

#if canImport(UIKit)
import UIKit

private struct AppleIDButtonRepresentable: UIViewRepresentable {
    let style: ASAuthorizationAppleIDButton.Style
    let type: ASAuthorizationAppleIDButton.ButtonType
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: type, authorizationButtonStyle: style)
        button.addTarget(context.coordinator, action: #selector(Coordinator.didTap), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func didTap() { action() }
    }
}
#elseif canImport(AppKit)
import AppKit

private struct AppleIDButtonRepresentable: NSViewRepresentable {
    let style: ASAuthorizationAppleIDButton.Style
    let type: ASAuthorizationAppleIDButton.ButtonType
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: type, authorizationButtonStyle: style)
        button.target = context.coordinator
        button.action = #selector(Coordinator.didTap)
        return button
    }

    func updateNSView(_ nsView: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func didTap() { action() }
    }
}
#endif

#Preview("Apple Sign-In Button") {
    AppleSignInButton()
        .padding()
        .authenticationStore(.previewUnauthenticated)
}
