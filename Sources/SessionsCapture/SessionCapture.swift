import AppEnvironment
import RulesCore
#if canImport(UIKit)
import Foundation
import MetricKit
import os
import SessionsCore
import UIKit

@MainActor
public final class SessionCapture {
    public let sessions: AppSessions
    private let store: any SessionStateStore
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var hangMonitor: HangMonitor?
    let metrics = MetricKitReports()
    public let diagnostics: SessionDiagnosticOutbox?
    private var tickCount = 0
    public private(set) var replay: SessionReplayCapture?
    public private(set) var isHeldBack = false
    private let launchGuard: SessionLaunchGuard
    private var settling = false
    private var settleTask: UIBackgroundTaskIdentifier = .invalid

    public init(sessions: AppSessions, store: any SessionStateStore = FileSessionStateStore.standard(),
                diagnostics: SessionDiagnosticOutbox? = nil, launchGuard: SessionLaunchGuard = .standard()) {
        self.launchGuard = launchGuard
        self.sessions = sessions
        self.store = store
        self.diagnostics = diagnostics ?? (sessions.sink as? any SessionDiagnosticSink).map { SessionDiagnosticOutbox(sink: $0) }
    }

    public func start(watchHangs: Bool = true) {
        guard observers.isEmpty, !isHeldBack else { return }
        guard launchGuard.begin() else {
            isHeldBack = true
            Logger(subsystem: SessionsSDK.name, category: "capture")
                .error("Sessions are not recorded in this version: the app ended within seconds of starting \(SessionLaunchGuard.unfinishedLimit) times in a row")
            return
        }
        settleSoon()
        sessions.closePrevious()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessions.enterBackground()
                self?.replay?.enterBackground()
                self?.sendDiagnostics()
            }
        })
        for name in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.enterForeground() }
            })
        }
        observers.append(center.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessions.keyboard(shown: true) }
        })
        observers.append(center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessions.keyboard(shown: false) }
        })
        observers.append(center.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                for window in Self.windows() { self?.attach(to: window) }
            }
        })
        for window in Self.windows() { attach(to: window) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.everyHalfSecond() }
        }
        if watchHangs {
            let monitor = HangMonitor(sessions: sessions, store: store)
            monitor.start()
            hangMonitor = monitor
        }
        metrics.onCrash = { [weak self] periodEnd in
            guard let self, SessionRules.crashIsFromPreviousRun(periodEndMs: periodEnd, previousStartedAt: self.sessions.previousSessionStartedAt) else { return }
            self.sessions.previousSessionCrashReported()
        }
        if diagnostics != nil {
            metrics.onDiagnostics = { [weak self] drafts in
                guard let self, let outbox = self.diagnostics else { return }
                let binary = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String
                let made = drafts.map { self.sessions.diagnostic($0, id: RandomSessionIDs.makeDiagnosticID(), appBinary: binary) }
                Task {
                    for diagnostic in made { await outbox.add(diagnostic) }
                    await outbox.flush()
                }
            }
            sendDiagnostics()
        }
        MXMetricManager.shared.add(metrics)
        if UIApplication.shared.applicationState == .active { enterForeground() }
    }

    private func settleSoon() {
        settling = true
        keepRunningWhileSettling()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepRunningWhileSettling() }
        })
        observers.append(center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settled() }
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(SessionLaunchGuard.settleMs)) { [weak self] in
            MainActor.assumeIsolated { self?.settled() }
        }
    }

    private func keepRunningWhileSettling() {
        guard settling, settleTask == .invalid else { return }
        settleTask = UIApplication.shared.beginBackgroundTask(withName: "sessions.launch") { [weak self] in
            MainActor.assumeIsolated { self?.settled() }
        }
    }

    private func settled() {
        guard settling else { return }
        settling = false
        launchGuard.finish()
        guard settleTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(settleTask)
        settleTask = .invalid
    }

    private func sendDiagnostics() {
        guard let outbox = diagnostics else { return }
        Task { await outbox.flush() }
    }

    private func enterForeground() {
        sessions.enterForeground()
        replay?.enterForeground()
    }

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        timer?.invalidate()
        timer = nil
        hangMonitor?.stop()
        hangMonitor = nil
        MXMetricManager.shared.remove(metrics)
        replay?.stop()
        replay = nil
        settled()
    }

    public func startReplay(_ recorder: SessionReplayRecorder, live: SessionLiveStream? = nil,
                            configuration: SessionReplayCapture.Configuration = .init()) {
        guard replay == nil, !isHeldBack else { return }
        let replay = SessionReplayCapture(capture: self, recorder: recorder, live: live, configuration: configuration)
        self.replay = replay
        replay.start()
    }

    private func attach(to window: UIWindow) {
        guard !Self.isSystemWindow(window),
              !(window.gestureRecognizers ?? []).contains(where: { $0 is SessionTapRecognizer }) else { return }
        let recognizer = SessionTapRecognizer(nameAt: { [weak window] point in
            guard let window else { return nil }
            return Self.targetName(at: point, in: window)
        }, report: { [weak self, weak window] point, target in
            guard let self, let window else { return }
            self.tapped(at: point, in: window, target: target)
        }, touch: { [weak self] down in
            self?.replay?.touch(down: down)
        })
        window.addGestureRecognizer(recognizer)
    }

    private func tapped(at point: CGPoint, in window: UIWindow, target: String?) {
        let space = window.screen.coordinateSpace
        let frame = window.convert(window.bounds, to: space)
        let onScreen = window.convert(point, to: space)
        sessions.tap(x: onScreen.x, y: onScreen.y,
                     window: SessionRect(x: frame.minX, y: frame.minY, w: frame.width, h: frame.height),
                     target: target)
        replay?.tapped()
    }

    static func targetName(at point: CGPoint, in window: UIWindow) -> String? {
        SessionViewMarks.shared.target(at: point, in: window) ?? accessibleName(at: point, in: window)
    }

    static func accessibleName(at point: CGPoint, in window: UIWindow) -> String? {
        var chain: [SessionRules.AccessibleView] = []
        var view = window.hitTest(point, with: nil)
        while let current = view, chain.count < SessionRules.accessibleDepth {
            let identifier = current.accessibilityIdentifier
            chain.append(.init(className: NSStringFromClass(type(of: current)),
                               isTextInput: current is UITextField || current is UITextView,
                               identifier: identifier,
                               isSymbolName: identifier.map { UIImage(systemName: $0) != nil } ?? false))
            view = current.superview
        }
        return SessionRules.accessibleName(chain)
    }

    static func isSystemIdentifier(_ identifier: String, on view: UIView) -> Bool {
        SessionRules.isSystemIdentifier(identifier, className: NSStringFromClass(type(of: view)),
                                        isSymbolName: UIImage(systemName: identifier) != nil)
    }

    private func everyHalfSecond() {
        if let window = Self.keyWindow() {
            let frame = window.convert(window.bounds, to: window.screen.coordinateSpace)
            sessions.updateWindow(SessionRect(x: frame.minX, y: frame.minY, w: frame.width, h: frame.height))
            if let scrollView = Self.mainScrollView(in: window) {
                sessions.scroll(SessionRules.scrollSample(offsetY: scrollView.contentOffset.y,
                                                          insetTop: scrollView.adjustedContentInset.top,
                                                          height: scrollView.bounds.height,
                                                          contentHeight: scrollView.contentSize.height))
            }
        }
        tickCount += 1
        if tickCount % 10 == 0 { sessions.tick() }
    }

    static func windows() -> [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }

    static func keyWindow() -> UIWindow? {
        windows().first { $0.isKeyWindow }
    }

    static func isSystemWindow(_ window: UIWindow) -> Bool {
        SessionRules.isSystemWindow(className: NSStringFromClass(type(of: window)))
    }

    public func blankReason(noCaptureScreens: Set<String> = []) -> SessionBlankReason? {
        SessionRules.blankReason(Self.captureScene(screen: sessions.currentScreen), noCaptureScreens: noCaptureScreens)
    }

    static func captureScene(screen: String?) -> SessionRules.CaptureScene {
        let roots = windows().filter { !$0.isHidden && $0.alpha > 0.01 && !isSystemWindow($0) }
            .compactMap(\.rootViewController).map { SessionScreenController($0) }
        var scene = SessionRules.captureScene(roots: roots, appActive: UIApplication.shared.applicationState == .active, screen: screen)
        if SessionViewMarks.shared.hasNoCaptureWithoutScreen() { scene.noCaptureMarked = true }
        if windows().contains(where: { !$0.isHidden && SessionRules.isAlertWindow(className: NSStringFromClass(type(of: $0))) }) { scene.alertShown = true }
        return scene
    }

    static func mainScrollView(in window: UIWindow) -> UIScrollView? {
        var views: [UIScrollView] = []
        func visit(_ view: UIView) {
            if view.isHidden || view.alpha < 0.01 { return }
            if let scroll = view as? UIScrollView { views.append(scroll) }
            view.subviews.forEach(visit)
        }
        visit(window)
        let candidates = views.map {
            SessionRules.ScrollCandidate(width: $0.bounds.width, height: $0.bounds.height,
                                         contentHeight: $0.contentSize.height, isTextView: $0 is UITextView)
        }
        return SessionRules.mainScrollView(candidates, windowWidth: window.bounds.width).map { views[$0] }
    }
}

struct SessionScreenController: SessionScreenNode {
    let hasNoCaptureMark: Bool
    let isAlert: Bool
    let shownChildren: [SessionScreenController]
    private let presentedScreens: [SessionScreenController]

    var presented: SessionScreenController? { presentedScreens.first }

    @MainActor
    init(_ controller: UIViewController) {
        hasNoCaptureMark = SessionViewMarks.shared.hasNoCapture(on: controller)
        isAlert = controller is UIAlertController
        let children: [UIViewController]
        switch controller {
        case let navigation as UINavigationController:
            children = navigation.viewControllers
        case let tabs as UITabBarController:
            children = tabs.selectedViewController.map { [$0] } ?? []
        case let split as UISplitViewController:
            children = split.viewControllers
        default:
            children = controller.children.filter { $0.viewIfLoaded?.window != nil }
        }
        shownChildren = children.map { SessionScreenController($0) }
        if let presented = controller.presentedViewController, presented.presentingViewController === controller {
            presentedScreens = [SessionScreenController(presented)]
        } else {
            presentedScreens = []
        }
    }
}

final class SessionTapRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let nameAt: @MainActor (CGPoint) -> String?
    private let report: @MainActor (CGPoint, String?) -> Void
    private let touch: @MainActor (Bool) -> Void
    private var startedAt: CGPoint?
    private var startedTarget: String?

    init(nameAt: @escaping @MainActor (CGPoint) -> String?, report: @escaping @MainActor (CGPoint, String?) -> Void,
         touch: @escaping @MainActor (Bool) -> Void) {
        self.nameAt = nameAt
        self.report = report
        self.touch = touch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if startedAt == nil, let first = touches.first {
            let point = first.location(in: view)
            startedAt = point
            startedTarget = nameAt(point)
            touch(true)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let start = startedAt {
            let end = touch.location(in: view)
            if SessionRules.isTap(fromX: start.x, fromY: start.y, toX: end.x, toY: end.y) { report(end, startedTarget) }
        }
        finish()
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish()
        state = .failed
    }

    override func reset() {
        finish()
    }

    private func finish() {
        if startedAt != nil { touch(false) }
        startedAt = nil
        startedTarget = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

final class MetricKitReports: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    @MainActor var onCrash: ((Int) -> Void)?
    @MainActor var onDiagnostics: (([SessionDiagnosticDraft]) -> Void)?

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let crashes = payloads.filter { !($0.crashDiagnostics ?? []).isEmpty }
        if let latest = crashes.max(by: { $0.timeStampEnd < $1.timeStampEnd }) {
            let end = Int(latest.timeStampEnd.timeIntervalSince1970 * 1000)
            Task { @MainActor in self.onCrash?(end) }
        }
        let drafts = payloads.flatMap(Self.drafts)
        if !drafts.isEmpty { Task { @MainActor in self.onDiagnostics?(drafts) } }
    }

    static func drafts(_ payload: MXDiagnosticPayload) -> [SessionDiagnosticDraft] {
        let from = Int(payload.timeStampBegin.timeIntervalSince1970 * 1000)
        let to = Int(payload.timeStampEnd.timeIntervalSince1970 * 1000)
        var out: [SessionDiagnosticDraft] = []
        for hang in payload.hangDiagnostics ?? [] {
            out.append(draft(hang, type: .hang, from: from, to: to, tree: hang.callStackTree, duration: hang.hangDuration))
        }
        for cpu in payload.cpuExceptionDiagnostics ?? [] {
            var d = draft(cpu, type: .cpuException, from: from, to: to, tree: cpu.callStackTree, duration: cpu.totalCPUTime)
            d.sampledMs = ms(cpu.totalSampledTime)
            out.append(d)
        }
        for launch in payload.appLaunchDiagnostics ?? [] {
            out.append(draft(launch, type: .launch, from: from, to: to, tree: launch.callStackTree, duration: launch.launchDuration))
        }
        for crash in payload.crashDiagnostics ?? [] {
            var d = draft(crash, type: .crash, from: from, to: to, tree: crash.callStackTree, duration: nil)
            let reason = crash.exceptionReason
            let found = SessionRules.crashMeta(
                exceptionType: crash.exceptionType?.intValue, exceptionCode: crash.exceptionCode?.intValue,
                signal: crash.signal?.intValue, terminationReason: crash.terminationReason,
                exceptionName: reason?.exceptionName, exceptionClassName: reason?.className)
            d.meta = (d.meta ?? [:]).merging(found) { _, new in new }
            out.append(d)
        }
        return out
    }

    static func ms(_ duration: Measurement<UnitDuration>) -> Int {
        Int(duration.converted(to: .milliseconds).value.rounded())
    }

    static func draft(_ diagnostic: MXDiagnostic, type: SessionDiagnosticType, from: Int, to: Int,
                      tree: MXCallStackTree, duration: Measurement<UnitDuration>?) -> SessionDiagnosticDraft {
        let meta = diagnostic.metaData
        var extra: [String: SessionValue] = [
            "platformArchitecture": .string(meta.platformArchitecture),
            "regionFormat": .string(meta.regionFormat),
            "isTestFlightApp": .bool(meta.isTestFlightApp),
            "lowPowerModeEnabled": .bool(meta.lowPowerModeEnabled),
            "pid": .int(Int(meta.pid))
        ]
        extra = extra.filter { if case .string(let s) = $0.value { !s.isEmpty } else { true } }
        let version = diagnostic.applicationVersion
        return SessionDiagnosticDraft(
            type: type, periodFrom: from, periodTo: to, durationMs: duration.map(ms),
            appVersion: version.range(of: #"^\d+\.\d+(\.\d+)?$"#, options: .regularExpression) != nil ? version : nil,
            build: meta.applicationBuildVersion.isEmpty ? nil : meta.applicationBuildVersion,
            osVersion: meta.osVersion, deviceModel: meta.deviceType.isEmpty ? nil : meta.deviceType,
            stack: tree.jsonRepresentation(), meta: extra)
    }
}

extension SessionLaunchGuard {
    public static func standard(bundle: Bundle = .main) -> SessionLaunchGuard {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let installed = bundle.executableURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let installedAt = installed.map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return SessionLaunchGuard(directory: base, version: [version, build, SessionsSDK.version, installedAt].joined(separator: " "))
    }
}

extension SessionDeviceInfo {
    @MainActor
    public static func current(environment: AppEnvironment = .current, uid: String? = nil, installID: String? = nil) -> SessionDeviceInfo {
        let bundle = Bundle.main
        let screen = SessionCapture.keyWindow()?.screen ?? UIScreen.main
        let locale = Locale.current
        return SessionDeviceInfo(
            installID: installID, uid: uid, platform: .ios,
            appVersion: AppVersion.normalized(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String),
            build: SessionRules.build(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String),
            environment: environment,
            lang: SessionRules.lang(code: locale.language.languageCode?.identifier, script: locale.language.script?.identifier),
            region: SessionRules.region(locale.region?.identifier),
            timeZone: TimeZone.current.identifier, osVersion: UIDevice.current.systemVersion,
            deviceModel: modelIdentifier(),
            screen: .init(w: screen.bounds.width, h: screen.bounds.height, scale: screen.scale))
    }

    static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return SessionRules.modelIdentifier(simulated: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], machine: machine)
    }
}

extension AppSessions {
    public convenience init(sink: any SessionSink, environment: AppEnvironment = .current,
                            store: any SessionStateStore = FileSessionStateStore.standard(),
                            configuration: Configuration = .init(),
                            uid: @escaping @MainActor () -> String? = { nil }) {
        self.init(sink: sink, deviceInfo: { SessionDeviceInfo.current(environment: environment, uid: uid()) },
                  store: store, configuration: configuration)
    }
}
#endif
