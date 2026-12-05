import AppLaunchCore
import SwiftUI

public struct WhatsNewCard<Art: View>: View {

    private let content: WhatsNewCardContent
    private let artFraction: CGFloat
    private let labels: WhatsNewLabels
    private let hasArt: Bool
    private let art: @MainActor (WhatsNewImage?, WhatsNewArtContext) -> Art
    private let onPrimary: @MainActor () -> Void
    private let onClose: @MainActor () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        _ content: WhatsNewCardContent,
        artFraction: CGFloat = 0.6,
        labels: WhatsNewLabels = .standard,
        onPrimary: @escaping @MainActor () -> Void,
        onClose: @escaping @MainActor () -> Void,
        @ViewBuilder art: @escaping @MainActor (WhatsNewImage?, WhatsNewArtContext) -> Art
    ) {
        self.init(content, artFraction: artFraction, labels: labels, hasArt: true,
                  onPrimary: onPrimary, onClose: onClose, art: art)
    }

    private init(
        _ content: WhatsNewCardContent,
        artFraction: CGFloat,
        labels: WhatsNewLabels,
        hasArt: Bool,
        onPrimary: @escaping @MainActor () -> Void,
        onClose: @escaping @MainActor () -> Void,
        art: @escaping @MainActor (WhatsNewImage?, WhatsNewArtContext) -> Art
    ) {
        self.content = content
        self.artFraction = min(max(artFraction, 0.5), 0.6)
        self.labels = labels
        self.hasArt = hasArt
        self.art = art
        self.onPrimary = onPrimary
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    if hasArt {
                        art(content.image, WhatsNewArtContext(animates: !reduceMotion))
                            .frame(maxWidth: .infinity)
                            .frame(height: proxy.size.height * artFraction)
                            .clipped()
                            .accessibilityHidden(true)
                    } else {
                        Spacer(minLength: 0)
                    }
                    words
                    Spacer(minLength: 0)
                }
            }
            Button(action: onPrimary) {
                primaryLabel
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("whatsNew.primary")
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var primaryLabel: Text {
        content.primaryLabel.map { Text($0) } ?? labels.primary
    }

    private var words: some View {
        VStack(spacing: 10) {
            Text(content.headline)
                .font(.title2.weight(.bold))
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Text(content.body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("whatsNew.card")
    }

    private var header: some View {
        HStack {
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(labels.close)
            .accessibilityIdentifier("whatsNew.close")
        }
        .frame(height: 44)
        .padding(.horizontal, 8)
    }
}

extension WhatsNewCard where Art == WhatsNewImageView {

    public init(
        _ content: WhatsNewCardContent,
        artFraction: CGFloat = 0.6,
        labels: WhatsNewLabels = .standard,
        onPrimary: @escaping @MainActor () -> Void,
        onClose: @escaping @MainActor () -> Void
    ) {
        self.init(content, artFraction: artFraction, labels: labels, hasArt: content.image != nil,
                  onPrimary: onPrimary, onClose: onClose) { image, _ in WhatsNewImageView(image) }
    }
}

public struct WhatsNewImageView: View {
    private let image: WhatsNewImage?

    public init(_ image: WhatsNewImage?) {
        self.image = image
    }

    public var body: some View {
        switch image {
        case let .asset(name):
            Image(name, bundle: .main)
                .resizable()
                .scaledToFit()
        case let .url(url, width, height):
            AsyncImage(url: url) { phase in
                if let loaded = phase.image {
                    loaded.resizable().scaledToFit()
                } else {
                    Color.clear
                }
            }
            .aspectRatio(CGFloat(width) / CGFloat(max(height, 1)), contentMode: .fit)
        case nil:
            EmptyView()
        }
    }
}

public struct WhatsNewArtContext: Hashable, Sendable {
    public let animates: Bool

    public init(animates: Bool) {
        self.animates = animates
    }
}

public struct WhatsNewLabels {
    public var primary: Text
    public var close: Text

    public init(primary: Text, close: Text) {
        self.primary = primary
        self.close = close
    }

    public static var standard: WhatsNewLabels {
        WhatsNewLabels(
            primary: Text(WhatsNewStrings.primary),
            close: Text(WhatsNewStrings.close)
        )
    }
}

enum WhatsNewStrings {
    static var primary: String { String(localized: "whats_new.primary", bundle: .module) }
    static var close: String { String(localized: "whats_new.close", bundle: .module) }
}
