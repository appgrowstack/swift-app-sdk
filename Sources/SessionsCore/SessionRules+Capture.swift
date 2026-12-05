import Foundation

public enum SessionBlankReason: String, Sendable, Codable, Equatable {
    case noCapture = "no_capture"
    case secure
    case maskingFailed = "masking_failed"
    case unsupported
}

public protocol SessionScreenNode {
    var hasNoCaptureMark: Bool { get }
    var isAlert: Bool { get }
    var shownChildren: [Self] { get }
    var presented: Self? { get }
}

extension SessionRules {
    public struct CaptureScene: Sendable, Equatable {
        public var noCaptureMarked: Bool
        public var alertShown: Bool
        public var appActive: Bool
        public var screen: String?

        public init(noCaptureMarked: Bool = false, alertShown: Bool = false, appActive: Bool = true, screen: String? = nil) {
            self.noCaptureMarked = noCaptureMarked
            self.alertShown = alertShown
            self.appActive = appActive
            self.screen = screen
        }
    }

    package static func captureScene<Node: SessionScreenNode>(roots: [Node], appActive: Bool = true, screen: String? = nil) -> CaptureScene {
        var scene = CaptureScene(appActive: appActive, screen: screen)
        var visited = 0
        func visit(_ node: Node) {
            visited += 1
            guard visited < 10_000 else { scene.noCaptureMarked = true; return }
            if node.hasNoCaptureMark { scene.noCaptureMarked = true }
            if node.isAlert { scene.alertShown = true }
            node.shownChildren.forEach(visit)
            if let presented = node.presented { visit(presented) }
        }
        roots.forEach(visit)
        return scene
    }

    package static func blankReason(_ scene: CaptureScene, noCaptureScreens: Set<String> = []) -> SessionBlankReason? {
        if !scene.appActive { return .unsupported }
        if scene.noCaptureMarked || scene.alertShown { return .noCapture }
        if let screen = scene.screen, noCaptureScreens.contains(screen) { return .noCapture }
        return nil
    }
}
