import Foundation

public enum SessionMaskMode: String, Sendable, Codable, Equatable {
    case marked
}

public protocol SessionLiveConnection: AnyObject, Sendable {
    func send(text: String) async throws
    func send(data: Data) async throws
    func receive() async throws -> String?
    func close()
}

public protocol SessionLiveConnecting: Sendable {
    func connect(_ offer: SessionLiveOffer) async throws -> any SessionLiveConnection
}

@MainActor
public final class SessionLiveStream {
    public let sessions: AppSessions
    private let connector: any SessionLiveConnecting
    private let clock: any SessionClock
    private var connection: (any SessionLiveConnection)?
    private var connecting = false
    private var offer: SessionLiveOffer?
    private var stoppedToken: String?
    private var lastFrameAt = 0
    public var windowSize: @MainActor () -> SessionSize = { SessionSize(w: 390, h: 844) }

    public private(set) var maxFps: Double = 2

    public init(sessions: AppSessions, connector: any SessionLiveConnecting, clock: any SessionClock = SystemSessionClock()) {
        self.sessions = sessions
        self.connector = connector
        self.clock = clock
        sessions.onLiveOffer = { [weak self] offer in self?.offered(offer) }
        sessions.onEvent = { [weak self] event in self?.send(event) }
    }

    public var isConnected: Bool { connection != nil }

    public func wantsFrame(atMs: Int) -> Bool {
        connection != nil && Double(atMs - lastFrameAt) >= 1000 / maxFps
    }

    public func sendFrame(_ data: Data, mime: String, w: Int, h: Int, masked: Bool, atMs: Int) {
        guard let connection, let startedAt = sessions.currentSessionStartedAt, wantsFrame(atMs: atMs) else { return }
        lastFrameAt = atMs
        let t = max(0, atMs - startedAt)
        let text = #"{"type":"frame","t":\#(t),"mime":"\#(mime)","w":\#(w),"h":\#(h),"masked":\#(masked)}"#
        Task {
            do {
                try await connection.send(text: text)
                try await connection.send(data: data)
            } catch {
                self.drop(connection)
            }
        }
    }

    public func close() {
        connection?.close()
        connection = nil
        sessions.liveConnected = false
    }

    private func offered(_ offer: SessionLiveOffer) {
        if let until = offer.untilMs, until <= clock.nowMs() { return }
        guard connection == nil, !connecting, offer.token != stoppedToken else { return }
        self.offer = offer
        connecting = true
        Task {
            defer { self.connecting = false }
            guard let opened = try? await connector.connect(offer) else { return }
            self.connection = opened
            self.sessions.liveConnected = true
            self.sendHello(on: opened)
            self.listen(on: opened, token: offer.token)
        }
    }

    private func sendHello(on connection: any SessionLiveConnection) {
        guard let id = sessions.currentSessionID else { return }
        let size = windowSize()
        let screen = sessions.currentScreen ?? "unknown"
        let text = #"{"type":"hello","session_id":"\#(id)","screen":"\#(screen)","w":\#(size.w),"h":\#(size.h)}"#
        Task {
            do { try await connection.send(text: text) } catch { self.drop(connection) }
        }
    }

    private func listen(on connection: any SessionLiveConnection, token: String) {
        Task {
            while true {
                let message: String?
                do { message = try await connection.receive() } catch { message = nil }
                guard let message else {
                    self.drop(connection)
                    return
                }
                guard let data = message.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let type = object["type"] as? String else { continue }
                if type == "stop" {
                    self.stoppedToken = token
                    connection.close()
                    self.drop(connection)
                    return
                }
                if type == "rate", let fps = object["max_fps"] as? Double, fps > 0 {
                    self.maxFps = min(2, fps)
                }
            }
        }
    }

    private func send(_ event: SessionEvent) {
        guard let connection, let body = try? JSONEncoder().encode(event), let json = String(data: body, encoding: .utf8) else { return }
        let text = #"{"type":"event","event":\#(json)}"#
        Task {
            do { try await connection.send(text: text) } catch { self.drop(connection) }
        }
    }

    private func drop(_ dropped: any SessionLiveConnection) {
        guard connection === dropped else { return }
        connection = nil
        sessions.liveConnected = false
    }
}
