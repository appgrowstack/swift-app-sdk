import Foundation
import RulesCore
import SurfaceCore

public enum TalkFailure: Error, Sendable, Hashable {
    case offline
    case limited
    case signedOut
    case unavailable
}

public protocol TalkTransport: Sendable {
    func answer(_ ask: TalkAsk) async throws -> AsyncThrowingStream<Data, any Error>
    func reportBad(call: String) async throws
}

public struct TalkAnswer: Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case live
        case done
        case failed(TalkFailure)
    }

    public var state: State
    public var cards: [TalkCard]
    public var call: String?

    public init(state: State = .live, cards: [TalkCard] = [], call: String? = nil) {
        self.state = state
        self.cards = cards
        self.call = call
    }
}

public struct TalkClient: Sendable {
    public static let limit = Duration.seconds(20)

    private let transport: any TalkTransport
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(transport: any TalkTransport, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.transport = transport
        self.sleep = sleep
    }

    public func answers(to ask: TalkAsk) -> AsyncStream<TalkAnswer> {
        let (stream, continuation) = AsyncStream.makeStream(of: TalkAnswer.self)
        let latest = LatestAnswer(continuation)
        let work = Task {
            await withTaskGroup(of: TalkAnswer.State?.self) { group in
                group.addTask { await read(ask, into: latest) }
                group.addTask {
                    do { try await sleep(Self.limit) } catch { return nil }
                    return .failed(.unavailable)
                }
                let ended = await group.next() ?? nil
                await latest.end(ended ?? .failed(.unavailable))
                group.cancelAll()
            }
        }
        continuation.onTermination = { _ in work.cancel() }
        return stream
    }

    public func reportBad(call: String) async throws {
        try await transport.reportBad(call: call)
    }

    private func read(_ ask: TalkAsk, into latest: LatestAnswer) async -> TalkAnswer.State {
        var reader = ScreenSurfaceStreamReader()
        do {
            for try await chunk in try await transport.answer(ask) {
                let arrived = reader.push(chunk)
                await latest.add(arrived.operations.compactMap(TalkCard.added(by:)), call: reader.call)
                switch arrived.state {
                case .live: continue
                case .done: return .done
                case .failed: return .failed(reader.failure == "limit" ? .limited : .unavailable)
                }
            }
            return .failed(.unavailable)
        } catch let failure as TalkFailure {
            return .failed(failure)
        } catch is URLError {
            return .failed(.offline)
        } catch {
            return .failed(.unavailable)
        }
    }
}

private actor LatestAnswer {
    private var answer = TalkAnswer()
    private let continuation: AsyncStream<TalkAnswer>.Continuation

    init(_ continuation: AsyncStream<TalkAnswer>.Continuation) {
        self.continuation = continuation
    }

    func add(_ cards: [TalkCard], call: String?) {
        guard answer.state == .live, !cards.isEmpty || answer.call != call else { return }
        answer.cards += cards
        answer.call = call
        continuation.yield(answer)
    }

    func end(_ state: TalkAnswer.State) {
        guard answer.state == .live else { return }
        answer.state = state
        continuation.yield(answer)
        continuation.finish()
    }
}
