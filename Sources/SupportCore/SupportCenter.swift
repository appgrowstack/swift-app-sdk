import Foundation
import Observation

@MainActor
@Observable
public final class SupportCenter {
    public private(set) var tickets: [SupportTicket] = []
    public private(set) var articles: [HelpArticle] = []
    public private(set) var isLoading = false
    public private(set) var lastError: SupportError?

    public let transport: any SupportTransport
    public var lang: String
    private let articleSource: (any HelpArticleSource)?
    private let context: @MainActor (_ screen: String?) -> SupportContext
    private let seen: UserDefaults
    private let seenKey: String

    public init(
        transport: any SupportTransport,
        articles: (any HelpArticleSource)? = nil,
        lang: String,
        context: @escaping @MainActor (_ screen: String?) -> SupportContext,
        seen: UserDefaults = .standard,
        storageKey: String = "default"
    ) {
        self.transport = transport
        self.articleSource = articles ?? (transport as? any HelpArticleSource)
        self.lang = lang
        self.context = context
        self.seen = seen
        self.seenKey = "swift-app-support.seen.\(storageKey)"
    }

    public var capabilities: SupportCapabilities { transport.capabilities }

    public var unreadCount: Int {
        tickets.filter(isUnread).count
    }

    public func isUnread(_ ticket: SupportTicket) -> Bool {
        guard let reply = ticket.latestReply else { return false }
        let last = seen.double(forKey: "\(seenKey).\(ticket.id)")
        return reply.at.timeIntervalSince1970 > last
    }

    public func markRead(_ ticket: SupportTicket) {
        guard let reply = ticket.latestReply else { return }
        seen.set(reply.at.timeIntervalSince1970, forKey: "\(seenKey).\(ticket.id)")
    }

    public func refresh() async {
        isLoading = true
        defer { isLoading = false }
        if capabilities.replies {
            do {
                tickets = try await transport.tickets()
                lastError = nil
            } catch let e as SupportError {
                lastError = e
            } catch {
                lastError = .transport(error.localizedDescription)
            }
        }
        await loadArticles()
    }

    public func loadArticles() async {
        if let source = articleSource, let loaded = try? await source.articles(lang: lang) { articles = loaded }
    }

    public func suggestions(for text: String, limit: Int = 3) -> [HelpArticle] {
        HelpSearch.search(text, in: articles, limit: limit)
    }

    @discardableResult
    public func submit(_ request: SupportRequest, screen: String? = nil) async throws -> SupportSubmission {
        var request = request
        if !capabilities.images { request.images = [] }
        let submission = try await transport.submit(request, context: context(screen), lang: lang)
        if capabilities.replies, let t = try? await transport.tickets() { tickets = t }
        return submission
    }

    public func reply(_ body: String, to ticket: SupportTicket) async throws {
        _ = try await transport.reply(body, to: ticket.id)
        if let t = try? await transport.tickets() { tickets = t }
    }
}
