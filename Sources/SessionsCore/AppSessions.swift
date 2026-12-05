import Foundation

@MainActor
public final class AppSessions {
    public struct Configuration: Sendable {
        public var keepProps: [String: [String]]
        public var marks: SessionMarkRules
        public var flushIntervalMs: Int
        public var maxPendingEvents: Int
        public var maxOutboxBatches: Int
        public var maxEventsPerBatch: Int
        public var backHintMs: Int

        public init(keepProps: [String: [String]] = [:], marks: SessionMarkRules = .standard,
                    flushIntervalMs: Int = 30_000, maxPendingEvents: Int = 5000, maxOutboxBatches: Int = 200,
                    maxEventsPerBatch: Int = 500, backHintMs: Int = 1000) {
            self.keepProps = keepProps
            self.marks = marks
            self.flushIntervalMs = flushIntervalMs
            self.maxPendingEvents = maxPendingEvents
            self.maxOutboxBatches = maxOutboxBatches
            self.maxEventsPerBatch = maxEventsPerBatch
            self.backHintMs = backHintMs
        }
    }

    public let sink: any SessionSink
    public private(set) var configuration: Configuration
    private let deviceInfo: @MainActor () -> SessionDeviceInfo
    private let store: any SessionStateStore
    private let clock: any SessionClock
    private let ids: any SessionIDGenerating

    private var state = SessionStoredState() { didSet { publishNow() } }
    private var started = false
    private var backgroundAt: Int?
    private var lastFlushAt = 0
    private var flushing = false
    private var flushTask: Task<Void, Never>?
    private var dirty = false
    private var disabled = false
    private var window: SessionRect
    private var navigator = Navigator() { didSet { publishNow() } }
    private var stack: [String] = []
    private nonisolated let nowBox = SessionNowBox()
    private var rage: RageDetector
    private var backHint: (via: SessionBackVia, at: Int)?
    private var dismissByAppAt: Int?
    private var scrolls: [String: SessionRules.ScrollDepth] = [:]
    private var lastScreen: String?

    private var lastFingerprint: String?
    private var deadCandidates: [DeadCandidate] = []
    private var afterTaps: [SessionRules.After] = []

    private struct DeadCandidate {
        var t: Int
        var x: Int
        var y: Int
        var screen: String
        var fingerprint: String
    }

    public private(set) var replayMode: SessionReplayMode = .buffer
    public private(set) var priorityHit = false
    public private(set) var previousSessionEndedBadly = false
    public private(set) var previousSessionID: String?
    public var isCapturing: Bool { state.open != nil && backgroundAt == nil && lastFingerprint != nil }
    public var liveConnected = false

    public var onReplayAnswer: (@MainActor (_ sessionID: String, _ mode: SessionReplayMode?, _ token: String?) -> Void)?
    public var onLiveOffer: (@MainActor (SessionLiveOffer) -> Void)?
    public var onEvent: (@MainActor (SessionEvent) -> Void)?
    public var onSessionStart: (@MainActor (String) -> Void)?
    public var onPriority: (@MainActor (String) -> Void)?
    public var replayStats: (@MainActor () -> SessionReplayStats?)?
    private var priorityLog: [SessionEvent] = []

    public init(sink: any SessionSink,
                deviceInfo: @escaping @MainActor () -> SessionDeviceInfo,
                store: any SessionStateStore = FileSessionStateStore.standard(),
                clock: any SessionClock = SystemSessionClock(),
                ids: any SessionIDGenerating = RandomSessionIDs(),
                configuration: Configuration = .init()) {
        self.sink = sink
        self.deviceInfo = deviceInfo
        self.store = store
        self.clock = clock
        self.ids = ids
        self.configuration = configuration
        let screen = deviceInfo().screen
        self.window = SessionRect(x: 0, y: 0, w: screen.w, h: screen.h)
        self.rage = RageDetector(window: SessionSize(w: screen.w, h: screen.h))
    }

    public private(set) static weak var current: AppSessions?

    public var currentSessionID: String? { state.open?.device.sessionID }
    public var currentSessionStartedAt: Int? { state.open?.device.startedAt }
    public var previousSessionStartedAt: Int? { state.lastClosed?.device.startedAt }
    public var currentScreen: String? { navigator.current }
    public nonisolated var now: SessionNow { nowBox.value }
    public var waitingBatches: Int { state.outbox.count + (state.open?.pending.isEmpty == false ? 1 : 0) }

    public func start(exit: SessionExitInfo = .none) {
        guard closePreviousOnce(exit: exit) else { return }
        begin(previousEnd: state.lastClosed?.reason ?? .unknown, previousID: state.lastClosed?.device.sessionID)
        scheduleFlush()
    }

    public func closePrevious(exit: SessionExitInfo = .none) {
        guard closePreviousOnce(exit: exit) else { return }
        state.running = false
        save()
        scheduleFlush()
    }

    private func closePreviousOnce(exit: SessionExitInfo) -> Bool {
        guard !started else { return false }
        started = true
        AppSessions.current = self
        state = store.load() ?? SessionStoredState()
        let hung = store.hangMarker()
        store.setHangMarker(false)
        if let open = state.open {
            let lastKind = hung ? "hang" : open.lastKind
            let decision = SessionRules.endReason(.init(
                platform: open.device.platform, androidAPI: exit.androidAPI, previousRecord: true,
                runningFlag: state.running, lastEvent: lastKind, metricKitCrash: exit.metricKitCrash,
                exitReason: exit.exitReason, crashHandler: state.crashRecorded))
            close(open, endAt: open.lastT, reason: decision.reason, lastKind: lastKind, runningFlag: state.running,
                  scrolls: open.scrolls)
        }
        state.crashRecorded = false
        return true
    }

    public func enterBackground() {
        guard state.open != nil, backgroundAt == nil else { return }
        closeRage()
        let now = clock.nowMs()
        let at = t(now)
        let front = state.open?.foregroundMs(at: at)
        record(.background(t: at, foregroundMs: front))
        state.open?.foregroundMs = front
        state.open?.foregroundSince = nil
        backgroundAt = now
        state.running = false
        forgetTaps()
        save()
        scheduleFlush()
    }

    public func enterForeground() {
        guard started else { return }
        let now = clock.nowMs()
        expireIfTimedOut(now)
        if state.open == nil {
            let resumed = backgroundAt != nil
            begin(previousEnd: state.lastClosed?.reason ?? .unknown, previousID: state.lastClosed?.device.sessionID)
            if let screen = lastScreen { enterScreen(screen, via: resumed ? .unknown : .launch) }
        } else if backgroundAt != nil {
            backgroundAt = nil
            record(.foreground(t: t(now)))
            let since = t(now)
            state.open?.foregroundSince = since
            state.running = true
        } else {
            return
        }
        save()
        scheduleFlush()
    }

    private func expireIfTimedOut(_ now: Int) {
        guard let open = state.open, let at = backgroundAt, now - at >= SessionRules.backgroundTimeoutMs else { return }
        close(open, endAt: max(0, at - open.device.startedAt), reason: .backgroundTimeout, lastKind: "background",
              runningFlag: false, scrolls: pendingScrolls())
        save()
        scheduleFlush()
    }

    public func tick() {
        guard state.open != nil, backgroundAt == nil else { return }
        let now = t(clock.nowMs())
        if let found = rage.expire(now: now) { recordRage(found) }
        resolveDead(now: now)
        if dirty { save() }
        let interval = liveConnected ? min(5000, configuration.flushIntervalMs) : configuration.flushIntervalMs
        if clock.nowMs() - lastFlushAt >= interval, state.open?.pending.isEmpty == false {
            scheduleFlush()
        }
    }

    public func screen(_ name: String, op: SessionRules.NavigationOp? = nil, by: SessionBackVia? = nil) {
        let now = clock.nowMs()
        expireIfTimedOut(now)
        lastScreen = name
        guard state.open != nil, name != navigator.current else { return }
        let move: SessionRules.NavigationOp
        if let op {
            move = op
        } else if navigator.current == nil {
            move = .launch
        } else if stack.count >= 2, stack[stack.count - 2] == name {
            move = .pop
        } else {
            move = .push
        }
        leaveScreen(at: now)
        var via = by
        if via == nil, move == .pop || move == .dismiss, let hint = backHint, now - hint.at <= configuration.backHintMs {
            via = hint.via
        }
        backHint = nil
        let byApp = (move == .pop || move == .dismiss) && dismissByAppAt.map { now - $0 <= configuration.backHintMs } == true
        dismissByAppAt = nil
        let events = navigator.move(.init(t: t(now), op: move, screen: name, by: via))
        switch move {
        case .launch, .tab: stack = [name]
        case .push, .sheet: stack.append(name)
        case .pop, .dismiss:
            if !stack.isEmpty { stack.removeLast() }
            if stack.last != name { if stack.isEmpty { stack = [name] } else { stack[stack.count - 1] = name } }
        }
        for event in events {
            switch event {
            case .screen(let t, let screen, let via):
                record(.screen(t: t, screen: screen, via: via, w: window.w, h: window.h, orientation: window.size.orientation))
            case .back(let t, let screen, let via):
                record(.back(t: t, screen: screen, via: via))
            case .quickBack(let t, let screen, let ms):
                if !byApp { record(.quickBack(t: t, screen: screen, ms: ms)) }
            }
        }
    }

    public func noteDismissByApp() {
        dismissByAppAt = clock.nowMs()
    }

    public func noteBack(via: SessionBackVia) {
        backHint = (via, clock.nowMs())
    }

    public func updateWindow(_ frame: SessionRect) {
        guard frame.w > 0, frame.h > 0 else { return }
        window = frame
        rage.window = frame.size
    }

    public func tap(x: Double, y: Double, window frame: SessionRect? = nil, target: String? = nil) {
        guard state.open != nil, backgroundAt == nil else { return }
        if let frame { updateWindow(frame) }
        let now = t(clock.nowMs())
        let position = SessionRules.normalizeTap(x: x, y: y, window: window)
        record(.tap(t: now, x: position.x, y: position.y, screen: screenName, target: target.flatMap { Self.isScreenName($0) ? $0 : nil }))
        if let found = rage.add(.init(t: now, x: x - window.x, y: y - window.y)) { recordRage(found) }
        if let fingerprint = lastFingerprint, deadCandidates.count < Self.maxDeadCandidates {
            deadCandidates.append(DeadCandidate(t: now, x: position.x, y: position.y, screen: screenName, fingerprint: fingerprint))
        }
    }

    public func scroll(_ sample: SessionRules.ScrollSample, list: String? = nil) {
        guard state.open != nil else { return }
        let key = list ?? ""
        let previous = scrolls[key]
        let maxRow = [previous?.maxRow, sample.row].compactMap { $0 }.max()
        let depth = SessionRules.ScrollDepth(maxRatio: max(previous?.maxRatio ?? 0, sample.ratio), maxRow: maxRow)
        if depth != previous {
            scrolls[key] = depth
            dirty = true
        }
    }

    public func scrollRow(_ row: Int, list: String) {
        guard state.open != nil, row >= 0 else { return }
        let previous = scrolls[list]
        let depth = SessionRules.ScrollDepth(maxRatio: previous?.maxRatio ?? 0, maxRow: max(previous?.maxRow ?? row, row))
        if depth != previous {
            scrolls[list] = depth
            dirty = true
        }
    }

    public func keyboard(shown: Bool) {
        expireIfTimedOut(clock.nowMs())
        guard state.open != nil else { return }
        record(.keyboard(t: t(clock.nowMs()), shown: shown))
    }

    public func observe(_ name: String, _ props: [String: SessionValue?] = [:], source: SessionRules.EventSource? = nil) {
        expireIfTimedOut(clock.nowMs())
        if name == "screen_viewed", let screen = (props["screen"] ?? nil)?.string, Self.isScreenName(screen) {
            self.screen(screen)
        }
        guard state.open != nil else { return }
        let now = t(clock.nowMs())
        let from = source ?? (SessionRules.commonCatalog.contains(name) ? .common : .app)
        let kept = SessionRules.keepProps(source: from, name: name, props: props, keepProps: configuration.keepProps)
        let limited = Dictionary(uniqueKeysWithValues: kept.props.sorted { $0.key < $1.key }.prefix(32).map { ($0.key, $0.value) })
        record(.event(t: now, name: name, props: limited, propsDropped: kept.propsDropped))
        if let mark = configuration.marks.mark(for: name, props: props, at: now) { record(mark) }
    }

    public func mark(_ kind: SessionMarkKind, ref: String, side: String? = nil) {
        expireIfTimedOut(clock.nowMs())
        guard state.open != nil, !ref.isEmpty else { return }
        record(.mark(t: t(clock.nowMs()), kind: kind, ref: String(ref.prefix(80)), side: side))
    }

    public static let recentHangsKept = 20

    public func hang(startedAtMs: Int, ms: Int) {
        store.setHangMarker(false)
        guard let open = state.open, ms >= 2000 else { return }
        let at = t(startedAtMs)
        record(.hang(t: at, ms: ms))
        let seen = SessionRecentHang(sessionID: open.device.sessionID, at: startedAtMs, t: at, ms: ms,
                                     appVersion: open.device.appVersion, build: open.device.build)
        state.recentHangs = Array(((state.recentHangs ?? []) + [seen]).suffix(Self.recentHangsKept))
        save()
    }

    public func diagnostic(_ draft: SessionDiagnosticDraft, id: String, appBinary: String? = nil) -> SessionDiagnostic {
        let info = deviceInfo()
        let hang = draft.kind == .hang
            ? SessionRules.matchHang(state.recentHangs ?? [], from: draft.periodFrom, to: draft.periodTo, durationMs: draft.durationMs)
            : nil
        let installID = (info.installID ?? state.installID ?? ids.makeInstallID()).lowercased()
        state.installID = installID
        return SessionDiagnostic(
            id: id, kind: draft.kind, installID: installID, platform: info.platform,
            appVersion: hang?.appVersion ?? draft.appVersion ?? info.appVersion,
            build: String((hang?.build ?? draft.build ?? info.build).prefix(32)),
            osVersion: SessionRules.osVersionNumber(draft.osVersion ?? info.osVersion),
            deviceModel: String((draft.deviceModel ?? info.deviceModel).prefix(64)), sdkVersion: info.sdkVersion,
            appBinary: appBinary.map { String($0.prefix(128)) }, periodFrom: draft.periodFrom, periodTo: draft.periodTo,
            durationMs: draft.durationMs, sampledMs: draft.sampledMs, sessionID: hang?.sessionID, hangT: hang?.t,
            stack: draft.stack, meta: draft.meta)
    }

    public func previousSessionCrashReported() {
        guard var closed = state.lastClosed else { return }
        let decision = SessionRules.endReason(.init(
            platform: closed.device.platform, previousRecord: true, runningFlag: closed.runningFlag,
            lastEvent: closed.lastKind, lateMetricKitCrash: true))
        guard let revised = decision.revised, revised != closed.reason else { return }
        appendToOutbox(SessionBatch(session: closed.device, seq: closed.nextSeq,
                                    events: [.end(t: closed.endT, reason: revised, foregroundMs: closed.foregroundMs)]))
        closed.nextSeq += 1
        closed.reason = revised
        state.lastClosed = closed
        save()
        scheduleFlush()
    }

    public func flush() async {
        await waitForSending()
        while flushing { await Task.yield() }
        await send()
    }

    private func send() async {
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }
        lastFlushAt = clock.nowMs()
        if state.open != nil, let stats = replayStats?() { record(.replayStats(t: t(clock.nowMs()), stats: stats)) }
        batchPending()
        save()
        while let batch = state.outbox.first {
            let reply: SessionSinkReply
            do { reply = try await sink.send(batch) } catch { break }
            state.outbox.removeAll { $0.session.sessionID == batch.session.sessionID && $0.seq == batch.seq }
            let current = batch.session.sessionID == currentSessionID
            switch reply {
            case .accepted(let replay, let keepProps, let uploadToken, let live):
                if current, let replay { replayMode = replay }
                if let keepProps { configuration.keepProps = keepProps }
                if replay != nil || uploadToken != nil { onReplayAnswer?(batch.session.sessionID, replay, uploadToken) }
                if current, let live { onLiveOffer?(live) }
            case .disabled:
                state.outbox.removeAll { $0.session.sessionID == batch.session.sessionID }
                if current {
                    disabled = true
                    state.open?.pending = []
                }
            }
            save()
        }
    }

    public func waitForSending() async {
        while let task = flushTask { await task.value }
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            await self?.send()
            self?.flushTask = nil
        }
    }

    private var screenName: String { navigator.current ?? "unknown" }

    private func t(_ now: Int) -> Int {
        guard let start = state.open?.device.startedAt else { return 0 }
        return max(0, now - start)
    }

    private func begin(previousEnd: SessionEndReason, previousID: String?) {
        let now = clock.nowMs()
        let info = deviceInfo()
        let installID = (info.installID ?? state.installID ?? ids.makeInstallID()).lowercased()
        state.installID = installID
        let device = SessionDevice(sessionID: ids.makeSessionID(), startedAt: now, info: info, installID: installID)
        let first = !state.hadSession
        state.hadSession = true
        state.running = true
        state.open = OpenSessionRecord(device: device, nextSeq: 0, lastKind: "start", lastT: 0,
                                       pending: [.start(t: 0, previousEnd: previousEnd, previousSessionID: previousID, first: first)])
        disabled = false
        backgroundAt = nil
        dismissByAppAt = nil
        forgetTaps()
        replayMode = .buffer
        priorityHit = false
        priorityLog = state.open?.pending.first.map { [$0] } ?? []
        previousSessionEndedBadly = [.crashed, .hung, .killed].contains(previousEnd)
        previousSessionID = previousID
        navigator = Navigator()
        stack = []
        scrolls = [:]
        backHint = nil
        rage = RageDetector(window: window.size)
        save()
        onSessionStart?(device.sessionID)
    }

    private func close(_ open: OpenSessionRecord, endAt endT: Int, reason: SessionEndReason, lastKind: String?,
                       runningFlag: Bool, scrolls: [OpenSessionRecord.Scroll]) {
        var record = open
        let front = open.foregroundMs(at: endT)
        let end = SessionEvent.end(t: endT, reason: reason, foregroundMs: front)
        if !disabled {
            record.pending += scrolls.map { .scroll(t: endT, screen: $0.screen, list: $0.list, maxRatio: $0.maxRatio, maxRow: $0.maxRow) }
            record.pending.append(end)
        }
        state.open = record
        if !priorityHit, priorityLog.first.map({ if case .start = $0 { true } else { false } }) == true {
            if !SessionRules.priorityHits(priorityLog + [end]).isEmpty {
                priorityHit = true
                onPriority?(open.device.sessionID)
            }
        }
        batchPending()
        let next = state.open?.nextSeq ?? record.nextSeq
        state.lastClosed = ClosedSessionRecord(device: open.device, nextSeq: next, endT: endT, reason: reason,
                                               lastKind: lastKind, runningFlag: runningFlag, foregroundMs: front)
        state.open = nil
        forgetTaps()
    }

    private func leaveScreen(at now: Int) {
        closeRage()
        guard navigator.current != nil else { return }
        for scroll in pendingScrolls() {
            record(.scroll(t: t(now), screen: scroll.screen, list: scroll.list, maxRatio: scroll.maxRatio, maxRow: scroll.maxRow))
        }
        scrolls = [:]
    }

    private func enterScreen(_ name: String, via: SessionScreenVia) {
        let now = t(clock.nowMs())
        navigator.enter(name, at: now)
        if stack.isEmpty { stack = [name] }
        record(.screen(t: now, screen: name, via: via, w: window.w, h: window.h, orientation: window.size.orientation))
    }

    private func pendingScrolls() -> [OpenSessionRecord.Scroll] {
        guard let screen = navigator.current else { return [] }
        return scrolls.sorted { $0.key < $1.key }.map {
            OpenSessionRecord.Scroll(screen: screen, list: $0.key.isEmpty ? nil : $0.key, maxRatio: $0.value.maxRatio, maxRow: $0.value.maxRow)
        }
    }

    private func closeRage() {
        if let found = rage.finish() { recordRage(found) }
    }

    private func recordRage(_ found: SessionRules.Rage) {
        record(.rage(t: found.t, x: found.x, y: found.y, count: found.count, screen: screenName))
    }

    private func record(_ event: SessionEvent) {
        guard !disabled, var open = state.open else { return }
        open.pending.append(event)
        if open.pending.count > configuration.maxPendingEvents {
            open.pending.removeFirst(open.pending.count - configuration.maxPendingEvents)
        }
        if case .replayStats = event {} else {
            open.lastKind = event.kind
            open.lastT = max(open.lastT, event.t)
        }
        open.scrolls = pendingScrolls()
        state.open = open
        dirty = true
        if !deadCandidates.isEmpty {
            switch event {
            case .screen: afterTaps.append(.init(t: event.t, k: .screen))
            case .event: afterTaps.append(.init(t: event.t, k: .event))
            default: break
            }
        }
        notePriority(event, sessionID: open.device.sessionID)
        onEvent?(event)
    }

    private func notePriority(_ event: SessionEvent, sessionID: String) {
        guard !priorityHit else { return }
        switch event {
        case .start, .rage, .dead, .hang, .mark, .end:
            priorityLog.append(event)
        case .event(_, let name, _, _) where name == "paywall_closed":
            priorityLog.append(event)
        default:
            return
        }
        priorityHit = !SessionRules.priorityHits(priorityLog).isEmpty
        if priorityHit { onPriority?(sessionID) }
    }

    func frameTaken(fingerprint: String?, atMs: Int) {
        guard let startedAt = state.open?.device.startedAt, backgroundAt == nil else { return }
        if let fingerprint, !deadCandidates.isEmpty {
            afterTaps.append(.init(t: max(0, atMs - startedAt), k: .frame, fingerprint: fingerprint))
        }
        lastFingerprint = fingerprint
        resolveDead(now: t(clock.nowMs()))
    }

    func framesStopped() {
        lastFingerprint = nil
    }

    private func resolveDead(now: Int) {
        guard !deadCandidates.isEmpty else { return }
        let due = deadCandidates.filter { now > $0.t + SessionRules.deadWindowMs + Self.deadSettleMs }
        guard !due.isEmpty else { return }
        deadCandidates.removeFirst(due.count)
        let after = afterTaps
        for candidate in due where SessionRules.isDead(capturing: true, tapAt: candidate.t,
                                                       fingerprintBefore: candidate.fingerprint, after: after) {
            record(.dead(t: candidate.t, x: candidate.x, y: candidate.y, screen: candidate.screen))
        }
        if let oldest = deadCandidates.first?.t { afterTaps.removeAll { $0.t <= oldest } } else { afterTaps = [] }
    }

    private func forgetTaps() {
        lastFingerprint = nil
        deadCandidates = []
        afterTaps = []
    }

    static let deadSettleMs = 1000
    static let maxDeadCandidates = 50

    private func batchPending() {
        guard var open = state.open, !open.pending.isEmpty else { return }
        let size = max(1, configuration.maxEventsPerBatch)
        var index = 0
        while index < open.pending.count {
            let chunk = Array(open.pending[index..<min(index + size, open.pending.count)])
            appendToOutbox(SessionBatch(session: open.device, seq: open.nextSeq, events: chunk))
            open.nextSeq += 1
            index += size
        }
        open.pending = []
        state.open = open
    }

    private func appendToOutbox(_ batch: SessionBatch) {
        state.outbox.append(batch)
        if state.outbox.count > configuration.maxOutboxBatches {
            state.outbox.removeFirst(state.outbox.count - configuration.maxOutboxBatches)
        }
    }

    private func save() {
        if state.open != nil { state.open?.scrolls = pendingScrolls() }
        store.save(state)
        dirty = false
    }

    static func isScreenName(_ name: String) -> Bool {
        name.range(of: "^[a-z][a-z0-9_]{0,47}$", options: .regularExpression) != nil
    }
}

extension AppSessions {
    private func publishNow() {
        nowBox.set(SessionNow(sessionID: state.open?.device.sessionID, screen: navigator.current))
    }
}

public struct SessionNow: Sendable, Equatable {
    public var sessionID: String?
    public var screen: String?

    public init(sessionID: String? = nil, screen: String? = nil) {
        self.sessionID = sessionID
        self.screen = screen
    }
}

final class SessionNowBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = SessionNow()

    var value: SessionNow { lock.withLock { stored } }

    func set(_ now: SessionNow) { lock.withLock { stored = now } }
}
