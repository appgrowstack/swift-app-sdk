import AnalyticsCore
import Foundation
import RulesCore
import os

public final class AnalyticsBatchSink: AnalyticsClient, Sendable {

    private let state: OSAllocatedUnfairLock<SpoolState>
    private let file: SpoolFile
    private let layout: BatchLayout
    private let policy: BatchPolicy
    private let app: String
    private let endpoint: URL
    private let authorize: @Sendable () async throws -> [String: String]
    private let uid: @Sendable () -> String?
    private let extraProps: @Sendable () -> [String: String]
    private let context: @Sendable () -> EnvelopeContext
    private let debug: @Sendable () -> EnvelopeDebug?
    private let transport: BatchTransport
    private let makeID: @Sendable () -> String
    private let now: @Sendable () -> Date

    public init(
        app: String,
        endpoint: URL,
        authorize: @escaping @Sendable () async throws -> [String: String] = { [:] },
        uid: @escaping @Sendable () -> String? = { nil },
        extraProps: @escaping @Sendable () -> [String: String] = { [:] },
        directory: URL = URL.applicationSupportDirectory.appending(path: "swift-analytics/events"),
        policy: BatchPolicy = .standard,
        context: @escaping @Sendable () -> EnvelopeContext = { .current() },
        debug: @escaping @Sendable () -> EnvelopeDebug? = { nil },
        transport: BatchTransport = .urlSession,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        precondition(
            app.wholeMatch(of: /[a-z][a-z0-9_]*/) != nil,
            "AnalyticsBatchSink: app は snake_case の短い名前（\(app)）"
        )
        let file = SpoolFile(directory: directory)
        var initial = SpoolState(events: file.load())
        initial.trim(to: policy.capacity)
        self.state = OSAllocatedUnfairLock(initialState: initial)
        self.file = file
        self.layout = BatchLayout(policy: policy)
        self.policy = policy
        self.app = app
        self.endpoint = endpoint
        self.authorize = authorize
        self.uid = uid
        self.extraProps = extraProps
        self.context = context
        self.debug = debug
        self.transport = transport
        self.makeID = makeID
        self.now = now
    }

    public func track(_ event: any AnalyticsEvent) {
        let device = context()
        let spooled = SpooledEvent(
            id: makeID(),
            name: event.name,
            occurredAt: BatchLayout.milliseconds(event.occurredAt ?? now()),
            props: Self.props(of: event, adding: extraProps()),
            appVersion: device.appVersion,
            build: device.build,
            uid: uid(),
            debug: debug()
        )
        let capacity = policy.capacity
        let threshold = policy.flushThreshold
        let startsFlush = state.withLock { state -> Bool in
            state.events.append(spooled)
            state.trim(to: capacity)
            state.generation += 1
            guard state.events.count >= threshold, !state.isAutoFlushPending else { return false }
            state.isAutoFlushPending = true
            return true
        }
        scheduleSave()
        if startsFlush {
            Task {
                _ = await self.flush()
                self.state.withLock { $0.isAutoFlushPending = false }
            }
        }
    }

    static func props(of event: any AnalyticsEvent, adding extra: [String: String]) -> [String: JSONValue] {
        var props = event.parameters.mapValues(JSONValue.init)
        for (key, value) in extra where !value.isEmpty && props[key] == nil {
            props[key] = .string(value)
        }
        return props
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {}

    @discardableResult
    public func flush() async -> FlushReport {
        await flush(ignoringInterval: false)
    }

    @discardableResult
    public func flush(ignoringInterval: Bool) async -> FlushReport {
        let started = now()
        let claim = state.withLock { state -> FlushReport.Status? in
            if state.isFlushing { return .busy }
            if let wait = state.receiverNotBefore, started < wait { return .throttled(until: wait) }
            if !ignoringInterval, let notBefore = state.notBefore, started < notBefore { return .throttled(until: notBefore) }
            state.isFlushing = true
            return nil
        }
        if let claim {
            return FlushReport(status: claim, delivered: 0, discarded: 0, remaining: pendingCount)
        }

        var delivered = 0
        var discarded = 0
        var status = FlushReport.Status.emptied
        let interval = policy.minimumInterval.timeInterval

        while true {
            let candidates = state.withLock { state -> [SpooledEvent] in
                guard let origin = state.events.first?.origin else { return [] }
                return Array(state.events.prefix(policy.maxEvents).prefix { $0.origin == origin })
            }
            guard let origin = candidates.first?.origin else { break }

            let header = layout.header(app: app, context: context(), origin: origin, sentAt: now())
            guard let batch = try? layout.batch(of: candidates, header: header) else { break }
            if !batch.oversized.isEmpty {
                remove(batch.oversized)
                discarded += batch.oversized.count
            }
            guard !batch.included.isEmpty else { continue }

            let attempt = now()
            state.withLock { $0.notBefore = attempt.addingTimeInterval(interval) }
            let outcome: BatchOutcome
            do {
                outcome = try await post(batch.body)
            } catch {
                status = .deferred(until: attempt.addingTimeInterval(interval))
                break
            }
            switch outcome {
            case .delivered:
                remove(batch.included)
                delivered += batch.included.count
                continue
            case .rejected:
                remove(batch.included)
                discarded += batch.included.count
                continue
            case let .retryLater(after):
                let wait = max(after?.timeInterval ?? 0, interval)
                let until = now().addingTimeInterval(wait)
                state.withLock {
                    $0.notBefore = until
                    $0.receiverNotBefore = until
                }
                status = .deferred(until: until)
            }
            break
        }

        state.withLock { $0.isFlushing = false }
        await save()
        return FlushReport(status: status, delivered: delivered, discarded: discarded, remaining: pendingCount)
    }

    public func purge() async {
        state.withLock { state in
            state.events.removeAll()
            state.notBefore = nil
            state.receiverNotBefore = nil
            state.generation += 1
        }
        await save()
    }

    public func save() async {
        await file.persist(from: state)
    }

    public var pendingCount: Int {
        state.withLock { $0.events.count }
    }

    private func post(_ body: Data) async throws -> BatchOutcome {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (field, value) in try await authorize() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let response = try await transport.perform(request)
        return BatchOutcome(status: response.statusCode, retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
    }

    private func remove(_ ids: [String]) {
        let doomed = Set(ids)
        state.withLock { state in
            state.events.removeAll { doomed.contains($0.id) }
            state.generation += 1
        }
    }

    private func scheduleSave() {
        let file = file
        let state = state
        Task { await file.persist(from: state) }
    }
}
