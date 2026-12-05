import Foundation

public struct SupportCapabilities: Sendable, Hashable {
    public var replies: Bool
    public var images: Bool

    public init(replies: Bool, images: Bool) {
        self.replies = replies
        self.images = images
    }
}

public protocol SupportTransport: Sendable {
    var capabilities: SupportCapabilities { get }

    func submit(_ request: SupportRequest, context: SupportContext, lang: String) async throws -> SupportSubmission

    func tickets() async throws -> [SupportTicket]

    func reply(_ body: String, to ticketID: String) async throws -> SupportMessage
}

public struct SupportSubmission: Sendable, Hashable {
    public var ticketID: String
    public var unsentImages: [SupportImage]

    public init(ticketID: String, unsentImages: [SupportImage] = []) {
        self.ticketID = ticketID
        self.unsentImages = unsentImages
    }
}

public protocol HelpArticleSource: Sendable {
    func articles(lang: String) async throws -> [HelpArticle]
}

public enum SupportError: Error, Sendable, Equatable {
    case rateLimited
    case notFound
    case rejected(status: Int, code: String, message: String)
    case transport(String)
    case unsupported
}
