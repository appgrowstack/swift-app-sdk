import DebugCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif
#if canImport(CoreMotion) && os(iOS)
import CoreMotion
#endif

public struct DebugBanner: View {
    public static let height: CGFloat = 22

    let menu: DebugMenu

    public init(menu: DebugMenu) {
        self.menu = menu
    }

    public var body: some View {
        if let text = menu.bannerText {
            Button { Task { await menu.open(via: .tap) } } label: {
                Text(text)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
                    .foregroundStyle(.white)
                    .background(Color.orange)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("debug.banner")
        }
    }
}

struct DebugBannerSpace: View {
    let menu: DebugMenu

    var body: some View {
        Color.clear
            .frame(height: menu.bannerText == nil ? 0 : DebugBanner.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct DebugQuestionDialog: ViewModifier {
    let menu: DebugMenu

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { menu.question != nil }, set: { if !$0 { menu.answer(nil) } }),
                                   titleVisibility: .visible) {
            switch menu.question {
            case .purchase?:
                ForEach(DebugPurchaseChoice.allCases, id: \.self) { choice in
                    Button(menu.text.purchase(choice)) { menu.answer(choice.rawValue) }
                }
            case .restore?:
                ForEach(DebugRestoreChoice.allCases, id: \.self) { choice in
                    Button(menu.text.restore(choice)) { menu.answer(choice.rawValue) }
                }
            case nil:
                EmptyView()
            }
        } message: {
            if case .purchase(let productID)? = menu.question { Text(productID) }
        }
    }

    private var title: String {
        switch menu.question {
        case .restore?: menu.text.restoreQuestion
        default: menu.text.purchaseQuestion
        }
    }
}

struct DebugOverlayRoot: View {
    @Bindable var menu: DebugMenu

    var body: some View {
        VStack(spacing: 0) {
            DebugBanner(menu: menu)
            Spacer(minLength: 0)
        }
        .sheet(isPresented: Binding(get: { menu.isOpen }, set: { if !$0 { menu.close() } })) {
            DebugMenuView(menu: menu)
        }
        .modifier(DebugQuestionDialog(menu: menu))
    }
}

struct DebugMenuHost: ViewModifier {
    let menu: DebugMenu
    @State private var shake = DebugShakeDetector()
    #if os(iOS)
    @State private var overlay = DebugOverlayWindow()
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .safeAreaInset(edge: .top, spacing: 0) { DebugBannerSpace(menu: menu) }
            .background(DebugSceneReader { scene in overlay.attach(to: scene, menu: menu) })
            .task(id: menu.visibility) { updateShake() }
        #else
        content
            .safeAreaInset(edge: .top, spacing: 0) { DebugBannerSpace(menu: menu) }
            .overlay(alignment: .top) { DebugOverlayRoot(menu: menu) }
        #endif
    }

    private func updateShake() {
        if menu.visibility.opens(.shake) {
            shake.start { Task { @MainActor in await menu.open(via: .shake) } }
        } else {
            shake.stop()
        }
    }
}

struct DebugTrigger: ViewModifier {
    let menu: DebugMenu
    @State private var taps: [Date] = []

    static let needed = 7
    static let window: TimeInterval = 3

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                let now = Date()
                taps = (taps + [now]).filter { now.timeIntervalSince($0) <= Self.window }
                guard taps.count >= Self.needed else { return }
                taps = []
                Task { await menu.open(via: .tap) }
            }
    }
}

extension View {
    public func debugMenu(_ menu: DebugMenu) -> some View {
        modifier(DebugMenuHost(menu: menu))
    }

    public func debugMenuTrigger(_ menu: DebugMenu) -> some View {
        modifier(DebugTrigger(menu: menu))
    }
}

enum DebugPasteboard {
    @MainActor
    static func copy(_ text: String) {
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

@MainActor
final class DebugShakeDetector {
    #if canImport(CoreMotion) && os(iOS)
    private let motion = CMMotionManager()
    private var spikes: [Date] = []
    #endif

    func start(_ onShake: @escaping @MainActor () -> Void) {
        #if canImport(CoreMotion) && os(iOS)
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.05
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            let force = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            MainActor.assumeIsolated {
                guard force > 2.3 else { return }
                let now = Date()
                self.spikes = (self.spikes + [now]).filter { now.timeIntervalSince($0) < 1 }
                if self.spikes.count >= 3 {
                    self.spikes = []
                    onShake()
                }
            }
        }
        #endif
    }

    func stop() {
        #if canImport(CoreMotion) && os(iOS)
        motion.stopAccelerometerUpdates()
        #endif
    }
}

#if os(iOS)
struct DebugSceneReader: UIViewRepresentable {
    let found: @MainActor (UIWindowScene) -> Void

    func makeUIView(context: Context) -> SceneView {
        let view = SceneView()
        view.found = found
        return view
    }

    func updateUIView(_ view: SceneView, context: Context) {}

    final class SceneView: UIView {
        var found: (@MainActor (UIWindowScene) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { found?(scene) }
        }
    }
}

final class DebugPassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return hit == rootViewController?.view ? nil : hit
    }
}

@MainActor
final class DebugOverlayWindow {
    private var window: UIWindow?

    func attach(to scene: UIWindowScene, menu: DebugMenu) {
        guard window?.windowScene !== scene else { return }
        let window = DebugPassthroughWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: DebugOverlayRoot(menu: menu))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.backgroundColor = .clear
        window.isHidden = false
        self.window = window
    }
}
#endif
