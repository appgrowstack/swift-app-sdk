import AppGrowStackCore
import Foundation
import SessionsCore

public struct AppGrowStackSessionSink: SessionSink, SessionDiagnosticSink {
    let stack: AppGrowStack

    public struct Failure: Error, Equatable {
        public let status: Int

        public init(status: Int) { self.status = status }
    }

    public func send(_ batch: SessionBatch) async throws -> SessionSinkReply {
        var batch = batch
        batch.session.installID = stack.installID
        var request = stack.request("POST", "/v1/sessions/batches", sdk: SessionsSDK.name, version: SessionsSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try batch.jsonData()
        let (data, response) = try await stack.send(request)
        if response.statusCode == 204 { return .disabled }
        switch AppGrowStackAnswer(status: response.statusCode) {
        case .accepted:
            guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return .accepted() }
            return .accepted(replay: answer.replay, keepProps: answer.policy?.events.keepProps,
                             uploadToken: answer.uploadToken, live: answer.live.flatMap { offer in
                                 URL(string: offer.url).map { SessionLiveOffer(token: offer.token, url: $0) }
                             })
        case .rejected:
            return .accepted()
        case .retryLater:
            throw Failure(status: response.statusCode)
        }
    }

    public func send(_ diagnostic: SessionDiagnostic) async throws -> SessionDiagnosticReply {
        try await AppGrowStackDiagnosticSink(stack: stack).send(diagnostic)
    }

    struct Answer: Decodable {
        var replay: SessionReplayMode
        var policy: Policy?
        var uploadToken: String?
        var live: Live?

        enum CodingKeys: String, CodingKey {
            case replay, policy, live
            case uploadToken = "upload_token"
        }

        struct Live: Decodable {
            var token: String
            var url: String
        }

        struct Policy: Decodable {
            var events: Events
        }

        struct Events: Decodable {
            var keepProps: [String: [String]]

            enum CodingKeys: String, CodingKey { case keepProps = "keep_props" }
        }
    }
}

public struct AppGrowStackReplaySink: SessionReplaySink {
    public static let mediaType = "application/vnd.appgrowstack.replay-segment"

    let stack: AppGrowStack

    public struct Failure: Error, Equatable {
        public let status: Int

        public init(status: Int) { self.status = status }
    }

    public func upload(_ segment: SessionReplayUpload) async throws -> SessionReplayUploadReply {
        var request = stack.request("PUT", "/v1/sessions/\(segment.sessionID)/segments/\(segment.seq)",
                                    sdk: SessionsSDK.name, version: SessionsSDK.version)
        request.setValue(Self.mediaType, forHTTPHeaderField: "Content-Type")
        request.setValue(stack.installID, forHTTPHeaderField: "X-Session-Install")
        request.setValue(segment.token, forHTTPHeaderField: "X-Session-Upload")
        request.httpBody = segment.body
        let (_, response) = try await stack.send(request)
        switch SessionRules.replayUploadAnswer(status: response.statusCode) {
        case .stored: return .stored
        case .dropSegment: return .dropSegment
        case .dropSession: return .dropSession
        case .retryLater: throw Failure(status: response.statusCode)
        }
    }
}

public struct AppGrowStackDiagnosticSink: SessionDiagnosticSink {
    let stack: AppGrowStack

    public struct Failure: Error, Equatable {
        public let status: Int

        public init(status: Int) { self.status = status }
    }

    public func send(_ diagnostic: SessionDiagnostic) async throws -> SessionDiagnosticReply {
        var diagnostic = diagnostic
        diagnostic.installID = stack.installID
        var request = stack.request("POST", "/v1/sessions/diagnostics", sdk: SessionsSDK.name, version: SessionsSDK.version)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostic.jsonData()
        let (_, response) = try await stack.send(request)
        switch AppGrowStackAnswer(status: response.statusCode) {
        case .accepted: return .stored
        case .rejected: return .dropped
        case .retryLater: throw Failure(status: response.statusCode)
        }
    }
}

public struct AppGrowStackLiveConnector: SessionLiveConnecting {
    let stack: AppGrowStack
    let session: URLSession

    func request(for offer: SessionLiveOffer) -> URLRequest {
        var request = stack.request("GET", "/v1/sessions/live", sdk: SessionsSDK.name, version: SessionsSDK.version)
        request.url = offer.url
        request.setValue(stack.installID, forHTTPHeaderField: "X-Session-Install")
        request.setValue(offer.token, forHTTPHeaderField: "Sec-WebSocket-Protocol")
        return request
    }

    public func connect(_ offer: SessionLiveOffer) async throws -> any SessionLiveConnection {
        let task = session.webSocketTask(with: request(for: offer))
        task.resume()
        return WebSocketLiveConnection(task: task)
    }
}

final class WebSocketLiveConnection: SessionLiveConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) { self.task = task }

    func send(text: String) async throws { try await task.send(.string(text)) }

    func send(data: Data) async throws { try await task.send(.data(data)) }

    func receive() async throws -> String? {
        while task.closeCode == .invalid {
            switch try await task.receive() {
            case .string(let text): return text
            case .data: continue
            @unknown default: continue
            }
        }
        return nil
    }

    func close() { task.cancel(with: .normalClosure, reason: nil) }
}

extension AppGrowStack {
    public func sessionSink() -> AppGrowStackSessionSink {
        AppGrowStackSessionSink(stack: self)
    }

    public func sessionReplaySink() -> AppGrowStackReplaySink {
        AppGrowStackReplaySink(stack: self)
    }

    public func sessionDiagnosticSink() -> AppGrowStackDiagnosticSink {
        AppGrowStackDiagnosticSink(stack: self)
    }

    public func sessionLiveConnector(session: URLSession = .shared) -> AppGrowStackLiveConnector {
        AppGrowStackLiveConnector(stack: self, session: session)
    }
}

extension AppGrowStack {
    public static let sessionIDProp = "session_id"
    public static let screenProp = "screen"

    public static func sessionEventProps(_ sessions: AppSessions?) -> [String: String] {
        guard let now = sessions?.now else { return [:] }
        var props: [String: String] = [:]
        if let id = now.sessionID, !id.isEmpty { props[sessionIDProp] = id }
        if let screen = now.screen, !screen.isEmpty { props[screenProp] = screen }
        return props
    }
}
