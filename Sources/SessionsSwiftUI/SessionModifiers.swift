import os
import SessionsCore
import SwiftUI
#if canImport(UIKit)
import SessionsCapture
import UIKit
#endif

extension View {
    public func sessionTarget(_ name: String) -> some View {
        modifier(SessionMarkerModifier(kind: .target(name)))
    }

    public func sessionLayer() -> some View {
        modifier(SessionLayerModifier())
    }

    public func sessionMask() -> some View {
        modifier(SessionMarkerModifier(kind: .mask))
    }

    public func sessionNoCapture() -> some View {
        modifier(SessionMarkerModifier(kind: .noCapture))
    }

    public func sessionScroll(_ name: String) -> some View {
        modifier(SessionScrollModifier(name: name))
    }

    public func sessionRow(_ index: Int, in list: String) -> some View {
        onAppear { AppSessions.current?.scrollRow(index, list: list) }
    }
}

struct SessionMarkerModifier: ViewModifier {
    enum Kind: Equatable {
        case target(String)
        case layer
        case mask
        case noCapture
    }

    let kind: Kind
    @Environment(\.sessionLayers) private var layers

    func body(content: Content) -> some View {
        content.modifier(SessionMarkPlacer(kind: kind, layers: layers))
    }
}

struct SessionLayerModifier: ViewModifier {
    @State private var id = UUID().uuidString
    @Environment(\.sessionLayers) private var outer

    func body(content: Content) -> some View {
        let layers = outer + [id]
        content
            .environment(\.sessionLayers, layers)
            .modifier(SessionMarkPlacer(kind: .layer, layers: layers))
    }
}

extension EnvironmentValues {
    @Entry var sessionLayers: [String] = []
}

struct SessionMarkPlacer: ViewModifier {
    let kind: SessionMarkerModifier.Kind
    let layers: [String]
    @StateObject private var handle = SessionMarkHandle()

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        let id = handle.id
        let spec = SessionMarkSpec(kind: markKind, layers: layers)
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                SessionViewMarks.shared.moved(id, kind: spec.kind, layers: spec.layers, frame: frame)
            }
            .onAppear { SessionViewMarks.shared.appeared(id, kind: spec.kind, layers: spec.layers) }
            .onDisappear { SessionViewMarks.shared.disappeared(id) }
            .onChange(of: spec) { _, spec in
                SessionViewMarks.shared.update(id, kind: spec.kind, layers: spec.layers)
            }
        #else
        content
        #endif
    }

    #if canImport(UIKit)
    private var markKind: SessionViewMarks.Kind {
        switch kind {
        case .target(let name): .target(name)
        case .layer: .layer
        case .mask: .mask
        case .noCapture: .noCapture
        }
    }
    #endif
}

#if canImport(UIKit)
struct SessionMarkSpec: Equatable {
    let kind: SessionViewMarks.Kind
    let layers: [String]
}
#endif

final class SessionMarkHandle: ObservableObject {
    let id: Int

    private static let counter = OSAllocatedUnfairLock(initialState: 0)

    init() {
        id = Self.counter.withLock { value in
            value += 1
            return value
        }
    }

    deinit {
        #if canImport(UIKit)
        let id = id
        if Thread.isMainThread {
            MainActor.assumeIsolated { SessionViewMarks.shared.remove(id) }
        } else {
            Task { @MainActor in SessionViewMarks.shared.remove(id) }
        }
        #endif
    }
}

struct SessionScrollModifier: ViewModifier {
    let name: String

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(for: SessionRules.ScrollSample.self) { geometry in
                SessionRules.ScrollSample(offsetY: geometry.contentOffset.y + geometry.contentInsets.top,
                                          height: geometry.containerSize.height,
                                          contentHeight: geometry.contentSize.height)
            } action: { _, sample in
                AppSessions.current?.scroll(sample, list: name)
            }
        } else {
            content
        }
    }
}
