#if canImport(UIKit)
import Foundation
import ImageIO
import Network
import QuartzCore
import SessionsCore
import UIKit

@MainActor
public final class SessionReplayCapture {
    public struct Configuration: Sendable {
        public var mask: SessionMaskMode
        public var noCaptureScreens: Set<String>
        public var jpegQuality: Double
        public var maxWidth: Double
        public var cost: SessionReplayFrameCost

        public init(mask: SessionMaskMode = .marked, noCaptureScreens: Set<String> = [],
                    jpegQuality: Double = 0.35, maxWidth: Double = SessionRules.frameWidth,
                    cost: SessionReplayFrameCost = Configuration.defaultCost) {
            self.mask = mask
            self.noCaptureScreens = noCaptureScreens
            self.jpegQuality = jpegQuality
            self.maxWidth = maxWidth
            self.cost = cost
        }

        public static var defaultCost: SessionReplayFrameCost {
            #if targetEnvironment(simulator)
            return SessionReplayFrameCost(stopP95Ms: nil)
            #else
            return SessionReplayFrameCost()
            #endif
        }
    }

    public let recorder: SessionReplayRecorder
    public let live: SessionLiveStream?
    public var configuration: Configuration
    private weak var capture: SessionCapture?

    private var timer: Timer?
    private let pathMonitor = NWPathMonitor()
    private var schedule = SessionReplaySchedule()
    private var encoding = false
    private var ticks = 0
    private var cost: SessionReplayFrameCost
    private var pace = SessionReplayPace()
    private var renderers = SessionReplayRendererChoice()
    private var lastFingerprint: String?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(capture: SessionCapture, recorder: SessionReplayRecorder, live: SessionLiveStream?, configuration: Configuration) {
        self.capture = capture
        self.recorder = recorder
        self.live = live
        self.configuration = configuration
        self.cost = configuration.cost
    }

    func start() {
        guard timer == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let recorder = recorder
        pathMonitor.pathUpdateHandler = { path in
            let network = SessionRules.replayNetwork(satisfied: path.status == .satisfied,
                                                     expensive: path.isExpensive, constrained: path.isConstrained)
            Task { @MainActor in recorder.network = network }
        }
        pathMonitor.start(queue: DispatchQueue(label: "sessions.replay.network", qos: .utility))
        live?.windowSize = { SessionCapture.keyWindow().map { SessionSize(w: $0.bounds.width, h: $0.bounds.height) } ?? SessionSize(w: 390, h: 844) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.everyTenthOfASecond() }
        }
        Task { await recorder.flush() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pathMonitor.cancel()
        recorder.closeSegment()
        live?.close()
    }

    func touch(down: Bool) {
        schedule.touch(down: down)
    }

    func tapped() {
        schedule.tapped(nowMs: Self.nowMs())
    }

    func enterBackground() {
        live?.close()
        let application = UIApplication.shared
        if backgroundTask == .invalid {
            backgroundTask = application.beginBackgroundTask(withName: "sessions.replay") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        }
        Task {
            await recorder.flush(closing: true)
            endBackgroundTask()
        }
    }

    func enterForeground() {
        schedule.enteredForeground(nowMs: Self.nowMs())
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func everyTenthOfASecond() {
        ticks += 1
        if ticks % 50 == 0 { checkPower() }
        if ticks % 20 == 0 { recorder.tick() }
        guard UIApplication.shared.applicationState != .background else { return }
        if schedule.sessionChanged(to: recorder.sessions.currentSessionID) {
            cost.reset()
            pace.reset()
            lastFingerprint = nil
            if recorder.paused == .degraded { recorder.paused = nil }
        }
        let now = Self.nowMs()
        schedule.screen(recorder.sessions.currentScreen, nowMs: now)
        let watched = live?.isConnected == true
        guard recorder.wantsFrames || watched else {
            schedule.nothingWanted()
            return
        }
        let scrolling = Self.keyWindow().flatMap { SessionCapture.mainScrollView(in: $0) }.map { $0.isTracking || $0.isDecelerating } ?? false
        let transitioning = Self.keyWindow().map(Self.isTransitioning) ?? false
        guard schedule.shouldTake(nowMs: now, scrolling: scrolling, transitioning: transitioning, encoding: encoding,
                                  intervalMs: pace.intervalMs(live: watched), eventGapMs: pace.eventGapMs(live: watched, nowMs: now)) else { return }
        takeFrame(at: now)
    }

    private func checkPower() {
        if recorder.paused == .degraded { return }
        let info = ProcessInfo.processInfo
        let device = UIDevice.current
        let thermal: SessionThermalLevel = switch info.thermalState {
        case .serious: .serious
        case .critical: .critical
        case .fair: .fair
        default: .nominal
        }
        pace.lowPower = info.isLowPowerModeEnabled
        let reason = SessionRules.replayPause(thermal: thermal,
                                              batteryUnplugged: device.batteryState == .unplugged,
                                              batteryLevel: Double(device.batteryLevel))
        if recorder.paused != reason { recorder.paused = reason }
    }

    private func takeFrame(at now: Int) {
        guard let capture, let window = Self.keyWindow(),
              let size = SessionRules.frameSize(width: window.bounds.width, height: window.bounds.height,
                                                maxWidth: configuration.maxWidth) else { return }
        let w = size.w
        let h = size.h
        if let reason = capture.blankReason(noCaptureScreens: configuration.noCaptureScreens) {
            recorder.add(.blank(reason, w: w, h: h), atMs: now)
            return
        }
        let started = CACurrentMediaTime()
        let mode = configuration.mask
        let rects = SessionRules.maskRects(scale: size.scale, imageW: w, imageH: h, nowMs: { CACurrentMediaTime() * 1000 }) {
            Self.partsToHide(in: window, mode: mode)
        }
        if rects.drop {
            recorder.add(.blank(.maskingFailed, w: w, h: h), atMs: now)
            return
        }
        let screen = recorder.sessions.currentScreen
        let plan = renderers.plan(screen: screen)
        var shots: [(SessionReplayRenderer, CGImage, Double)] = []
        let wanted: [SessionReplayRenderer] = switch plan {
        case .one(let renderer): [renderer]
        case .both: [.hierarchy, .layer]
        }
        for renderer in wanted {
            let from = CACurrentMediaTime()
            if let image = Self.render(window, renderer: renderer, size: size) {
                shots.append((renderer, image, (CACurrentMediaTime() - from) * 1000))
            }
        }
        noteDuration((CACurrentMediaTime() - started) * 1000)
        guard let first = shots.first else {
            recorder.add(.blank(.unsupported, w: w, h: h), atMs: now)
            return
        }
        if case .one(let renderer) = plan { renderers.spent(renderer, ms: first.2) }
        let comparing = plan == .both && shots.count == 2 ? ImageBox(image: shots[1].1) : nil
        let times = shots.map(\.2)
        let masked = !rects.rects.isEmpty
        let box = ImageBox(image: first.1)
        let hide = rects.rects
        let quality = configuration.jpegQuality
        encoding = true
        Task.detached(priority: .utility) { [weak self] in
            let same = comparing.map { Self.sameRender(box.image, $0.image) }
            let image = Self.hiding(hide, in: box.image) ?? box.image
            let jpeg = Self.jpeg(image, quality: quality)
            let fingerprint = Self.fingerprint(image)
            guard let self else { return }
            await self.encoded(jpeg, fingerprint: fingerprint, w: w, h: h, masked: masked, atMs: now)
            if let same, times.count == 2 {
                await self.compared(screen: screen, same: same, hierarchyMs: times[0], layerMs: times[1])
            }
        }
    }

    private func compared(screen: String?, same: Bool, hierarchyMs: Double, layerMs: Double) {
        renderers.compared(screen: screen, same: same, hierarchyMs: hierarchyMs, layerMs: layerMs)
    }

    static func render(_ window: UIWindow, renderer: SessionReplayRenderer, size: SessionFrameSize) -> CGImage? {
        guard let context = CGContext(data: nil, width: size.w, height: size.h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.translateBy(x: 0, y: CGFloat(size.h))
        context.scaleBy(x: size.scale, y: -size.scale)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        switch renderer {
        case .hierarchy:
            guard window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) else { return nil }
        case .layer:
            window.layer.render(in: context)
        }
        return context.makeImage()
    }

    nonisolated static func hiding(_ rects: [SessionRules.PixelRect], in image: CGImage) -> CGImage? {
        guard !rects.isEmpty else { return image }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.setFillColor(gray: 0, alpha: 1)
        for rect in rects { context.fill(CGRect(x: rect.x, y: image.height - rect.y - rect.h, width: rect.w, height: rect.h)) }
        return context.makeImage()
    }

    nonisolated static func sameRender(_ a: CGImage, _ b: CGImage) -> Bool {
        guard let left = gray(a), let right = gray(b) else { return false }
        return SessionReplayRendererChoice.sameRender(left, right)
    }

    nonisolated static func gray(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? pixels : nil
    }

    private func encoded(_ jpeg: Data?, fingerprint: String?, w: Int, h: Int, masked: Bool, atMs now: Int) {
        encoding = false
        guard let jpeg, let fingerprint else { return }
        pace.sent(bytes: fingerprint == lastFingerprint ? 0 : jpeg.count, atMs: now)
        lastFingerprint = fingerprint
        if recorder.wantsFrames {
            recorder.add(.image(jpeg, mime: "image/jpeg", w: w, h: h, masked: masked, fingerprint: fingerprint), atMs: now)
        }
        live?.sendFrame(jpeg, mime: "image/jpeg", w: w, h: h, masked: masked, atMs: now)
    }

    private func noteDuration(_ ms: Double) {
        pace.spent(ms: ms, atMs: Self.nowMs())
        let verdict = cost.add(ms)
        recorder.frameCost = cost.percentiles
        if verdict == .degraded, recorder.paused != .degraded {
            recorder.paused = .degraded
        }
    }

    static func partsToHide(in window: UIWindow, mode: SessionMaskMode) -> [SessionRect?] {
        let bounds = window.bounds
        switch mode {
        case .marked:
            return SessionViewMarks.shared.masks(in: window)
                + SessionRules.partsToHide(root: SessionMaskView(view: window, window: window),
                                           bounds: SessionRect(x: bounds.minX, y: bounds.minY, w: bounds.width, h: bounds.height))
        }
    }

    static func isPasswordField(_ view: UIView) -> Bool {
        if let field = view as? UITextField {
            return SessionRules.isPasswordField(secureEntry: field.isSecureTextEntry, passwordContent: isPasswordContent(field.textContentType))
        }
        if let text = view as? UITextView {
            return SessionRules.isPasswordField(secureEntry: text.isSecureTextEntry, passwordContent: isPasswordContent(text.textContentType))
        }
        return false
    }

    static func isPasswordContent(_ type: UITextContentType?) -> Bool {
        type == .password || type == .newPassword
    }

    nonisolated static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    nonisolated static func fingerprint(_ image: CGImage) -> String? {
        let (width, height) = SessionRules.fingerprintSize
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? SessionRules.fingerprint(gray: pixels) : nil
    }

    nonisolated static func nowMs() -> Int { Int((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

    static func keyWindow() -> UIWindow? { SessionCapture.keyWindow() }

    static func isTransitioning(_ window: UIWindow) -> Bool {
        var controller = window.rootViewController
        while let current = controller {
            if current.transitionCoordinator != nil || current.isBeingPresented || current.isBeingDismissed { return true }
            if let navigation = current as? UINavigationController, navigation.transitionCoordinator != nil { return true }
            controller = current.presentedViewController
        }
        return false
    }
}

@MainActor
struct SessionMaskView: SessionMaskNode {
    let view: UIView
    let window: UIWindow

    var isShown: Bool { !view.isHidden && view.alpha >= 0.01 }

    var hidesWhole: Bool { SessionReplayCapture.isPasswordField(view) }

    var frameInWindow: SessionRect? {
        var frame = view.convert(view.bounds, to: window)
        if let shown = view.layer.presentation(), let windowShown = window.layer.presentation() {
            frame = frame.union(shown.convert(shown.bounds, to: windowShown))
        }
        guard !frame.isNull, !frame.isInfinite else { return nil }
        return SessionRect(x: frame.minX, y: frame.minY, w: frame.width, h: frame.height)
    }

    var children: [SessionMaskView] { view.subviews.map { SessionMaskView(view: $0, window: window) } }
}

private struct ImageBox: @unchecked Sendable {
    let image: CGImage
}
#endif
