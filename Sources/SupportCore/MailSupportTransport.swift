import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public struct MailSupportTransport: SupportTransport {
    public let to: String
    private let open: @Sendable (URL) async -> Bool

    public init(to: String, open: @escaping @Sendable (URL) async -> Bool = MailSupportTransport.openWithSystem) {
        self.to = to
        self.open = open
    }

    public var capabilities: SupportCapabilities { SupportCapabilities(replies: false, images: false) }

    public func submit(_ request: SupportRequest, context: SupportContext, lang: String) async throws -> SupportSubmission {
        guard await open(mailtoURL(request, context: context)) else { throw SupportError.transport("no mail app") }
        return SupportSubmission(ticketID: "mail")
    }

    public func tickets() async throws -> [SupportTicket] { [] }

    public func reply(_ body: String, to ticketID: String) async throws -> SupportMessage {
        throw SupportError.unsupported
    }

    func mailtoURL(_ request: SupportRequest, context: SupportContext) -> URL {
        let subject = request.subject?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = String(request.body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = to
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject?.isEmpty == false ? String(subject!.prefix(120)) : "[\(request.category.rawValue)]"),
            URLQueryItem(name: "body", value: body + "\n\n---\n" + context.readableLines.joined(separator: "\n"))
        ]
        return components.url!
    }

    public static let openWithSystem: @Sendable (URL) async -> Bool = { @MainActor url in
        #if canImport(UIKit)
        return await UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        return NSWorkspace.shared.open(url)
        #else
        return false
        #endif
    }
}

extension SupportContext {
    public var readableLines: [String] {
        var lines = [
            "App: \(appVersion) (\(build)) \(environment.channel)",
            "Device: \(platform) \(osVersion) \(deviceModel)"
        ]
        if let isPremium { lines.append("Premium: \(isPremium ? "yes" : "no")") }
        if let screen { lines.append("Screen: \(screen)") }
        if let sessionID { lines.append("Session: \(sessionID)") }
        if !recentEvents.isEmpty { lines.append("Recent: " + recentEvents.prefix(5).map(\.name).joined(separator: ", ")) }
        if !campaignsShown.isEmpty { lines.append("Campaigns: " + campaignsShown.prefix(3).map(\.campaign).joined(separator: ", ")) }
        return lines
    }
}
