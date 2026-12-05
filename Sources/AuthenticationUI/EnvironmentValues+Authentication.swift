import SwiftUI
import Authentication

public extension EnvironmentValues {
    @Entry var authenticationStore: AuthenticationStore? = nil
}

public extension View {
    func authenticationStore(_ store: AuthenticationStore) -> some View {
        environment(\.authenticationStore, store)
    }
}
