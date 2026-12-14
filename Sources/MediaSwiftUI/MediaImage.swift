import MediaCore
import SwiftUI

#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#endif

extension EnvironmentValues {
    @Entry public var mediaLibrary: MediaLibrary? = nil
}

extension Image {
    init?(mediaFile url: URL) {
        #if canImport(UIKit)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        self.init(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(contentsOf: url) else { return nil }
        self.init(nsImage: image)
        #else
        return nil
        #endif
    }
}

public struct MediaImage: View {
    let name: String
    let fallback: Image
    let contentMode: ContentMode
    @Environment(\.mediaLibrary) private var environmentLibrary
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: Image?
    @State private var width: Double?

    public init(name: String, fallback: Image? = nil, contentMode: ContentMode = .fit) {
        self.name = name
        self.fallback = fallback ?? Image(MediaBundled.name(for: name))
        self.contentMode = contentMode
    }

    private var library: MediaLibrary? { environmentLibrary ?? MediaLibrary.current }

    private var appearance: MediaAppearance { colorScheme == .dark ? .dark : .light }

    public var body: some View {
        (loaded ?? fallback)
            .resizable()
            .aspectRatio(contentMode: contentMode)
            .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 > 0 ? $0 : nil }
            .task(id: width) { await load() }
            .accessibilityLabel(Text(altText ?? ""))
    }

    private var altText: String? {
        guard let alt = library?.entry(name)?.alt, !alt.isEmpty else { return nil }
        let lang = library?.device().lang
        if let lang, let exact = alt[lang] { return exact }
        if let lang, let match = alt.keys.sorted().first(where: { MediaLang.matches([$0], lang) }) { return alt[match] }
        return alt["en"] ?? alt.values.first
    }

    private func load() async {
        guard loaded == nil, let width, let library else { return }
        let scale = Double(displayScale)
        if let url = library.cachedFile(name, kind: .image, appearance: appearance, displayWidth: width, scale: scale), let image = Image(mediaFile: url) {
            loaded = image
            return
        }
        guard let url = await library.file(name, kind: .image, appearance: appearance, displayWidth: width, scale: scale).url,
              let image = Image(mediaFile: url), loaded == nil else { return }
        loaded = image
    }
}
