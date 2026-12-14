#if canImport(SwiftUI) && (os(iOS) || os(macOS) || os(visionOS))
import SwiftUI

public struct LinkPasteButton: View {
    private let links: AppLinks

    public init(_ links: AppLinks) {
        self.links = links
    }

    public var body: some View {
        PasteButton(payloadType: String.self) { texts in
            Task { @MainActor in links.receivePaste(texts.first) }
        }
        .onAppear { links.pasteOffered() }
        .onDisappear { links.declinePaste() }
    }
}
#endif
