@MainActor
package final class ScreenRemoval {
    private var isRemoved: @MainActor () -> Bool

    package init(_ isRemoved: @escaping @MainActor () -> Bool = { false }) {
        self.isRemoved = isRemoved
    }

    package var wasRemoved: Bool { isRemoved() }

    package func mark() {
        isRemoved = { true }
    }
}
