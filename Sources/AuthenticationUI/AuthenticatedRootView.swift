import SwiftUI
import Authentication

public struct AuthenticatedRootView<
    LoadingView: View,
    UnauthenticatedView: View,
    ErrorView: View,
    AuthenticatedView: View
>: View {
    @Environment(\.authenticationStore) private var store

    private let loadingView: () -> LoadingView
    private let unauthenticatedView: () -> UnauthenticatedView
    private let errorView: (any Error) -> ErrorView
    private let authenticatedView: (AuthUser) -> AuthenticatedView

    public init(
        @ViewBuilder loading: @escaping () -> LoadingView,
        @ViewBuilder unauthenticated: @escaping () -> UnauthenticatedView,
        @ViewBuilder error: @escaping (any Error) -> ErrorView,
        @ViewBuilder authenticated: @escaping (AuthUser) -> AuthenticatedView
    ) {
        self.loadingView = loading
        self.unauthenticatedView = unauthenticated
        self.errorView = error
        self.authenticatedView = authenticated
    }

    public var body: some View {
        if let store {
            content(for: store.state)
        } else {
            ConfigurationErrorView()
        }
    }

    @ViewBuilder
    private func content(for state: AuthenticationState) -> some View {
        switch state {
        case .checking:
            loadingView()
        case .unauthenticated:
            unauthenticatedView()
        case .authenticated(let user):
            authenticatedView(user)
        case .error(let error):
            errorView(error)
        }
    }
}

private struct ConfigurationErrorView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 60))
                .foregroundStyle(.red)
            Text("Authentication configuration error")
                .font(.title)
            Text("No AuthenticationStore is set in the environment")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}

#Preview("Unauthenticated") {
    AuthenticatedRootView(
        loading: { ProgressView() },
        unauthenticated: {
            VStack(spacing: 16) {
                Text("Sign in").font(.title)
                GoogleSignInButton()
                AppleSignInButton()
            }
            .padding(.horizontal, 32)
        },
        error: { Text("Error: \($0.localizedDescription)") },
        authenticated: { user in Text("Welcome, \(user.id)") }
    )
    .authenticationStore(.previewUnauthenticated)
}
