#if canImport(UIKit)
import QuartzCore
import SessionsCore
import UIKit

@MainActor
struct SessionRenderLayer: SessionLayerNode {
    let layer: CALayer
    let root: CALayer
    let toRoot: CGAffineTransform?

    init(root: CALayer) {
        self.init(layer: root, root: root, toRoot: .identity)
    }

    private init(layer: CALayer, root: CALayer, toRoot: CGAffineTransform?) {
        self.layer = layer
        self.root = root
        self.toRoot = toRoot
    }

    static let effectClasses: [AnyClass] = ["CABackdropLayer", "CAPortalLayer"].compactMap(NSClassFromString)
    static let glassClasses: [AnyClass] = ["CASDFLayer"].compactMap(NSClassFromString)
    static let glassFilter = "glass"
    static let effectCompositing: Set<String> = ["destOut", "destIn"]
    static let externalClasses: [AnyClass] = ["CALayerHost", "CAMetalLayer", "CAEAGLLayer", "AVPlayerLayer", "AVSampleBufferDisplayLayer"]
        .compactMap(NSClassFromString)
    static let externalViews: [AnyClass] = ["WKWebView"].compactMap(NSClassFromString)
    static let imageLayerName = "ImageLayer"

    var isShown: Bool { !layer.isHidden && layer.opacity > 0 }

    private static var layerKinds: [ObjectIdentifier: SessionLayerKind] = [:]
    private static var externalDelegates: [ObjectIdentifier: Bool] = [:]

    var kind: SessionLayerKind {
        let byClass = Self.kind(of: type(of: layer))
        if byClass == .effect, hasGlassFilter { return .glass }
        if byClass == .effect || byClass == .glass || byClass == .external { return byClass }
        if let filter = layer.compositingFilter, Self.effectCompositing.contains(String(describing: filter)) { return .effect }
        if let delegate = layer.delegate, Self.isExternal(type(of: delegate)) { return .external }
        if byClass == .image, isPlainImage { return .image }
        return .drawn
    }

    private static func kind(of layerClass: AnyClass) -> SessionLayerKind {
        let key = ObjectIdentifier(layerClass)
        if let known = layerKinds[key] { return known }
        let kind: SessionLayerKind = if glassClasses.contains(where: { layerClass.isSubclass(of: $0) }) {
            .glass
        } else if effectClasses.contains(where: { layerClass.isSubclass(of: $0) }) {
            .effect
        } else if externalClasses.contains(where: { layerClass.isSubclass(of: $0) }) {
            .external
        } else if NSStringFromClass(layerClass).hasSuffix(imageLayerName) {
            .image
        } else {
            .drawn
        }
        layerKinds[key] = kind
        return kind
    }

    private static func isExternal(_ delegateClass: AnyObject.Type) -> Bool {
        let key = ObjectIdentifier(delegateClass)
        if let known = externalDelegates[key] { return known }
        let external = (delegateClass as? AnyClass).map { type in externalViews.contains { type.isSubclass(of: $0) } } ?? false
        externalDelegates[key] = external
        return external
    }

    private var hasGlassFilter: Bool {
        layer.filters?.contains { String(describing: $0).localizedCaseInsensitiveContains(Self.glassFilter) } ?? false
    }

    var hasShadow: Bool { layer.shadowOpacity > 0 }

    var clipsToBounds: Bool { layer.masksToBounds }

    var frameInRoot: SessionRect { inRoot(layer.bounds) }

    var drawnInRoot: SessionRect {
        guard layer.borderWidth > 0 else { return frameInRoot }
        return inRoot(layer.bounds.insetBy(dx: -layer.borderWidth, dy: -layer.borderWidth))
    }

    func forEachChild(_ body: (SessionRenderLayer) -> Void) {
        guard let sublayers = layer.sublayers else { return }
        let passes = CATransform3DIsIdentity(layer.sublayerTransform) && !layer.isGeometryFlipped
        for child in sublayers {
            let childToRoot = passes ? toRoot.flatMap { parent in Self.toParent(child)?.concatenating(parent) } : nil
            body(SessionRenderLayer(layer: child, root: root, toRoot: childToRoot))
        }
    }

    private func inRoot(_ rect: CGRect) -> SessionRect {
        Self.rect(toRoot.map { rect.applying($0) } ?? layer.convert(rect, to: root))
    }

    private static func toParent(_ layer: CALayer) -> CGAffineTransform? {
        guard CATransform3DIsAffine(layer.transform) else { return nil }
        let bounds = layer.bounds
        let anchor = layer.anchorPoint
        return CGAffineTransform(translationX: -(bounds.minX + anchor.x * bounds.width), y: -(bounds.minY + anchor.y * bounds.height))
            .concatenating(CATransform3DGetAffineTransform(layer.transform))
            .concatenating(CGAffineTransform(translationX: layer.position.x, y: layer.position.y))
    }

    private var isPlainImage: Bool {
        layer.contents != nil && layer.sublayers?.isEmpty ?? true && layer.mask == nil && layer.borderWidth == 0
            && layer.backgroundColor.map { $0.alpha == 0 } ?? true
    }

    private static func rect(_ frame: CGRect) -> SessionRect {
        guard !frame.isNull, !frame.isInfinite else { return SessionRect(x: .nan, y: .nan, w: .nan, h: .nan) }
        return SessionRect(x: frame.minX, y: frame.minY, w: frame.width, h: frame.height)
    }
}

@MainActor
final class SessionGlassShots {
    private var reuse = SessionGlassReuse()
    private var image: CGImage?

    func canReuse(_ areas: [SessionRect], nowMs: Int) -> Bool {
        image != nil && reuse.canReuse(areas, nowMs: nowMs)
    }

    func taken(_ image: CGImage, areas: [SessionRect], nowMs: Int) {
        self.image = image
        reuse.taken(areas, nowMs: nowMs)
    }

    func draw(_ areas: [SessionRect], in bounds: CGRect, context: CGContext) {
        guard let image, !areas.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: areas.map { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h).integral })
        UIImage(cgImage: image).draw(in: bounds)
    }

    func clear() {
        image = nil
        reuse.clear()
    }
}

@MainActor
final class SessionLayerImages {
    static let limit = 24

    private struct Look: Equatable {
        var size: CGSize
        var gravity: CALayerContentsGravity
        var rect: CGRect
        var center: CGRect
        var filter: CALayerContentsFilter

        init(_ layer: CALayer) {
            size = layer.bounds.size
            gravity = layer.contentsGravity
            rect = layer.contentsRect
            center = layer.contentsCenter
            filter = layer.minificationFilter
        }
    }

    private struct Entry {
        let source: AnyObject
        let look: Look
        let image: CGImage
    }

    private struct Swapped {
        let layer: CALayer
        let contents: Any?
        let gravity: CALayerContentsGravity
        let rect: CGRect
        let center: CGRect
    }

    private var entries: [Entry] = []
    private var swapped: [Swapped] = []

    func clear() {
        entries = []
    }

    func swap(_ layers: [CALayer], scale: CGFloat) {
        for layer in layers {
            guard let source = layer.contents as AnyObject?, let image = image(of: layer, source: source, scale: scale) else { continue }
            swapped.append(Swapped(layer: layer, contents: layer.contents, gravity: layer.contentsGravity,
                                   rect: layer.contentsRect, center: layer.contentsCenter))
            layer.contents = image
            layer.contentsGravity = .resize
            layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            layer.contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
    }

    func restore() {
        for item in swapped {
            item.layer.contents = item.contents
            item.layer.contentsGravity = item.gravity
            item.layer.contentsRect = item.rect
            item.layer.contentsCenter = item.center
        }
        swapped = []
    }

    private func image(of layer: CALayer, source: AnyObject, scale: CGFloat) -> CGImage? {
        let look = Look(layer)
        if let index = entries.firstIndex(where: { $0.source === source && $0.look == look }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.image
        }
        let width = Int((look.size.width * scale).rounded(.up))
        let height = Int((look.size.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 4096, height <= 4096,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        let probe = CALayer()
        probe.bounds = CGRect(origin: .zero, size: look.size)
        probe.contents = source
        probe.contentsGravity = look.gravity
        probe.contentsRect = look.rect
        probe.contentsCenter = look.center
        probe.contentsScale = layer.contentsScale
        probe.minificationFilter = look.filter
        probe.render(in: context)
        guard let image = context.makeImage() else { return nil }
        entries.append(Entry(source: source, look: look, image: image))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        return image
    }
}
#endif
